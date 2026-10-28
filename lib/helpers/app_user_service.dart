import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:mixroom/config/legal_config.dart';
import 'package:mixroom/core/analytics/analytics_service.dart';
import 'package:mixroom/core/analytics/marketing_service.dart';
import 'package:mixroom/core/crash_reporting/crash_reporting_service.dart';
import 'package:mixroom/core/privacy/privacy_preferences.dart';
import 'package:mixroom/core/privacy/comment_training_consent.dart';
import 'package:mixroom/helpers/authenticated_cloud_download.dart';
import 'package:mixroom/config/app_api_config.dart';
import 'package:mixroom/helpers/auth_service.dart';
import 'package:mixroom/models/app_user_models.dart';
import 'package:mixroom/models/auth_user_profile.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppUserService extends ChangeNotifier {
  AppUserService({
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  static const String _prefsKeyPrefix = 'mixroom.app_user.profile.v1';
  static const String _pendingSignupConsentKeyPrefix =
      'mixroom.app_user.signup_legal_consent.v1';
  static const String _pendingLocaleSyncKeyPrefix =
      'mixroom.app_user.locale_sync.v1';
  static const String _welcomeSeenKeyPrefix =
      'mixroom.app_user.welcome_seen.v1';

  final http.Client _httpClient;

  AuthService? _auth;
  VoidCallback? _authListener;

  AppUserSnapshot? _current;
  bool _isLoading = false;
  bool _isInitialized = false;
  String? _lastError;
  DateTime? _lastSyncedAtUtc;
  String? _boundUserId;
  String? _boundSignature;
  bool _isSyncingPendingConsent = false;
  bool _isSyncingPendingLocale = false;
  bool _hasPendingSignupProfileSync = false;
  bool _isResolvingPostSignIn = false;
  Future<void>? _refreshInFlight;

  AppUserSnapshot? get current => _current;
  bool get isLoading => _isLoading;
  bool get isInitialized => _isInitialized;
  String? get lastError => _lastError;
  DateTime? get lastSyncedAtUtc => _lastSyncedAtUtc;
  bool get supportsRemoteProfileEdits => AppApiConfig.hasApiBaseUrl;
  bool get hasPendingSignupProfileSync => _hasPendingSignupProfileSync;
  bool get isResolvingPostSignIn => _isResolvingPostSignIn;

  void bindAuth(AuthService auth) {
    if (identical(_auth, auth)) return;
    _detachAuthListener();
    _auth = auth;
    _authListener = _handleAuthStateChanged;
    auth.addListener(_authListener!);
    _handleAuthStateChanged();
  }

  Future<void> refresh({
    bool force = false,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) return;
    if (_isLoading) {
      await (_refreshInFlight ?? Future<void>.value());
      return;
    }
    if (!force && !_isProfileStale) return;

    final refreshCompleter = Completer<void>();
    _refreshInFlight = refreshCompleter.future;
    _isLoading = true;
    notifyListeners();

    try {
      if (!AppApiConfig.hasApiBaseUrl) {
        _setFallbackFromAuth(user, notify: false);
        _lastError = null;
        _isInitialized = true;
        return;
      }

      final response = await auth.authorizedRequest(
        (token) => _httpClient.get(
          _buildUri('/v1/users/me'),
          headers: <String, String>{
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          },
        ).timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw StateError('Session expired. Please sign in again.');
        }
        throw StateError(
          _extractErrorMessage(
                response.body,
                fallback:
                    'User bootstrap request failed (${response.statusCode}).',
              ) ??
              'User bootstrap request failed (${response.statusCode}).',
        );
      }

      var nextProfile =
          _parseProfileResponse(response.body, fallbackUser: user);
      final consentSyncedProfile = await _syncPendingSignupConsent(
        user: user,
        currentProfile: nextProfile,
      );
      if (consentSyncedProfile != null) {
        nextProfile = consentSyncedProfile;
      }
      final localeSyncedProfile = await _syncPendingLocalePreference(
        user: user,
        currentProfile: nextProfile,
      );
      if (localeSyncedProfile != null) {
        nextProfile = localeSyncedProfile;
      }

      _current = nextProfile;
      _syncAnalyticsProfile(_current);
      await _applyTelemetryPreferenceFromProfile(_current);
      await PrivacyPreferences.setProductEmailsEnabled(
        _current!.newsletterOptIn,
      );
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;
      await _writeCachedProfile(user.userId, _current!);
      if (_current!.hasSeenWelcomeOnboarding) {
        await _writeWelcomeSeenFlag(user.userId, true);
      }
    } catch (e) {
      _lastError = e.toString().replaceFirst('Bad state: ', '');
      _isInitialized = true;
      if (_current == null) {
        _setFallbackFromAuth(user, notify: false);
      }
    } finally {
      _isLoading = false;
      final inFlight = refreshCompleter;
      _refreshInFlight = null;
      if (!inFlight.isCompleted) {
        inFlight.complete();
      }
      notifyListeners();
    }
  }

  Future<void> updateProfile({
    required String displayName,
    required String username,
    String? birthdate,
    String? musicProfile,
    required String bio,
    String? avatarUrl,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) {
      throw StateError('No active account.');
    }
    if (!supportsRemoteProfileEdits) {
      throw StateError('App profile backend is not configured yet.');
    }
    if (_isLoading) return;

    _isLoading = true;
    notifyListeners();

    try {
      final body = <String, dynamic>{
        'display_name': displayName.trim(),
        'username': username.trim(),
        'birthdate':
            (birthdate ?? '').trim().isEmpty ? null : birthdate!.trim(),
        'music_profile': (musicProfile ?? '').trim().isEmpty
            ? null
            : musicProfile!.trim().toLowerCase(),
        'bio': bio.trim(),
      };
      if (avatarUrl != null) {
        body['avatar_url'] = avatarUrl.trim();
      }

      final response = await auth.authorizedRequest(
        (token) => _httpClient
            .patch(
              _buildUri('/v1/users/me'),
              headers: <String, String>{
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(body),
            )
            .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw StateError('Session expired. Please sign in again.');
        }
        throw StateError(
          _extractErrorMessage(
                response.body,
                fallback: 'Profile update failed (${response.statusCode}).',
              ) ??
              'Profile update failed (${response.statusCode}).',
        );
      }

      _current = _parseProfileResponse(
        response.body,
        fallbackUser: auth.signedInUser ?? user,
      );
      _syncAnalyticsProfile(_current);
      await _applyTelemetryPreferenceFromProfile(_current);
      await PrivacyPreferences.setProductEmailsEnabled(
        _current!.newsletterOptIn,
      );
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;
      await _writeCachedProfile(user.userId, _current!);
    } catch (e) {
      _lastError = e.toString().replaceFirst('Bad state: ', '');
      _isInitialized = true;
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> uploadAvatar(List<int> jpegBytes) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) {
      throw StateError('No active account.');
    }
    if (!supportsRemoteProfileEdits) {
      throw StateError('App profile backend is not configured yet.');
    }

    final imageData = 'data:image/jpeg;base64,${base64Encode(jpegBytes)}';
    try {
      final response = await auth.authorizedRequest(
        (token) => _httpClient
            .post(
              _buildUri('/v1/users/me/avatar'),
              headers: <String, String>{
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, String>{'image_data': imageData}),
            )
            .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw StateError('Session expired. Please sign in again.');
        }
        throw StateError(
          _extractErrorMessage(
                response.body,
                fallback: 'Could not update your photo.',
              ) ??
              'Could not update your photo.',
        );
      }

      _current = _parseProfileResponse(
        response.body,
        fallbackUser: auth.signedInUser ?? user,
      );
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;
      await _writeCachedProfile(user.userId, _current!);
    } catch (e) {
      _lastError = e.toString().replaceFirst('Bad state: ', '');
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  Future<void> deleteAvatar() async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) {
      throw StateError('No active account.');
    }
    if (!supportsRemoteProfileEdits) {
      throw StateError('App profile backend is not configured yet.');
    }

    try {
      final response = await auth.authorizedRequest(
        (token) => _httpClient
            .delete(
              _buildUri('/v1/users/me/avatar'),
              headers: <String, String>{
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
              },
            )
            .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw StateError('Session expired. Please sign in again.');
        }
        throw StateError(
          _extractErrorMessage(
                response.body,
                fallback: 'Could not remove your photo.',
              ) ??
              'Could not remove your photo.',
        );
      }

      _current = _parseProfileResponse(
        response.body,
        fallbackUser: auth.signedInUser ?? user,
      );
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;
      await _writeCachedProfile(user.userId, _current!);
    } catch (e) {
      _lastError = e.toString().replaceFirst('Bad state: ', '');
      rethrow;
    } finally {
      notifyListeners();
    }
  }

  Future<void> updateNewsletterPreference({
    required bool newsletterOptIn,
    String? localeCode,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) {
      throw StateError('No active account.');
    }
    if (!supportsRemoteProfileEdits) {
      throw StateError('App profile backend is not configured yet.');
    }
    if (_isLoading) return;

    final acceptedAt = DateTime.now().toUtc();
    final safeLocaleCode = (localeCode ?? '').trim();

    _isLoading = true;
    notifyListeners();

    try {
      final response = await auth.authorizedRequest(
        (token) => _httpClient
            .patch(
              _buildUri('/v1/users/me'),
              headers: <String, String>{
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{
                'newsletter_opt_in': newsletterOptIn,
                'newsletter_opt_in_at':
                    newsletterOptIn ? acceptedAt.toIso8601String() : null,
                if (safeLocaleCode.isNotEmpty) 'locale_code': safeLocaleCode,
              }),
            )
            .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw StateError('Session expired. Please sign in again.');
        }
        throw StateError(
          _extractErrorMessage(
                response.body,
                fallback:
                    'Marketing email preference update failed (${response.statusCode}).',
              ) ??
              'Marketing email preference update failed (${response.statusCode}).',
        );
      }

      _current = _parseProfileResponse(
        response.body,
        fallbackUser: auth.signedInUser ?? user,
      );
      _syncAnalyticsProfile(_current);
      await _applyTelemetryPreferenceFromProfile(_current);
      await PrivacyPreferences.setProductEmailsEnabled(
        _current!.newsletterOptIn,
      );
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;
      await _writeCachedProfile(user.userId, _current!);
    } catch (e) {
      _lastError = e.toString().replaceFirst('Bad state: ', '');
      _isInitialized = true;
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> updateCommentTrainingPreference(bool enabled) async {
    final auth = _auth;
    if (auth == null ||
        !auth.isSignedIn ||
        !supportsRemoteProfileEdits ||
        _isLoading) {
      throw StateError('Comment training preference is unavailable.');
    }
    final operation = CloudDownloadOperation(auth);
    _isLoading = true;
    notifyListeners();
    try {
      if (!enabled) {
        await CommentTrainingConsent.setEnabled(
          false,
          accountId: operation.accountId,
        );
      }
      final response = await auth
          .authorizedRequest((token) async {
            operation.check();
            final request =
                http.AbortableRequest(
                    'PATCH',
                    _buildUri('/v1/users/me'),
                    abortTrigger: operation.aborted,
                  )
                  ..followRedirects = false
                  ..headers.addAll({
                    'Authorization': 'Bearer $token',
                    'Content-Type': 'application/json',
                    'Accept': 'application/json',
                  })
                  ..body = jsonEncode({'comment_training_enabled': enabled});
            final incoming = await _httpClient.send(request);
            final bytes = <int>[];
            await for (final chunk in incoming.stream) {
              operation.check();
              if (bytes.length + chunk.length > 64 * 1024) {
                throw const FormatException('Profile response too large.');
              }
              bytes.addAll(chunk);
            }
            return http.Response.bytes(
              bytes,
              incoming.statusCode,
              headers: incoming.headers,
            );
          })
          .timeout(
            Duration(seconds: AppApiConfig.requestTimeoutSeconds),
            onTimeout: () {
              operation.cancel();
              throw TimeoutException('Preference update deferred.');
            },
          );
      operation.check();
      if (response.statusCode != 200) {
        throw StateError('Comment training preference could not be updated.');
      }
      final profile = _parseProfileResponse(
        response.body,
        fallbackUser: auth.signedInUser!,
      );
      if (profile.userId != operation.accountId ||
          profile.commentTrainingEnabled != enabled) {
        throw StateError('Comment training preference was not confirmed.');
      }
      _current = profile;
      await _writeCachedProfile(operation.accountId, profile);
      operation.check();
      await CommentTrainingConsent.setEnabled(
        enabled,
        accountId: operation.accountId,
      );
      _lastError = null;
    } finally {
      operation.dispose();
      _isLoading = false;
      notifyListeners();
    }
  }
  Future<void> updateTelemetryPreference({
    required bool telemetryEnabled,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) {
      throw StateError('No active account.');
    }
    if (!supportsRemoteProfileEdits) {
      throw StateError('App profile backend is not configured yet.');
    }
    if (_isLoading) return;

    final enabledAt = DateTime.now().toUtc();
    final previousValue = _current?.telemetryEnabled ?? true;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await auth.authorizedRequest(
        (token) => _httpClient
            .patch(
              _buildUri('/v1/users/me'),
              headers: <String, String>{
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{
                'telemetry_enabled': telemetryEnabled,
                'telemetry_enabled_at':
                    telemetryEnabled ? enabledAt.toIso8601String() : null,
              }),
            )
            .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw StateError('Session expired. Please sign in again.');
        }
        throw StateError(
          _extractErrorMessage(
                response.body,
                fallback:
                    'Telemetry preference update failed (${response.statusCode}).',
              ) ??
              'Telemetry preference update failed (${response.statusCode}).',
        );
      }

      _current = _parseProfileResponse(
        response.body,
        fallbackUser: auth.signedInUser ?? user,
      );
      _syncAnalyticsProfile(_current);
      await _applyTelemetryPreferenceFromProfile(_current);
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;
      await _writeCachedProfile(user.userId, _current!);
    } catch (e) {
      await _applyTelemetryPreference(enabled: previousValue);
      _lastError = e.toString().replaceFirst('Bad state: ', '');
      _isInitialized = true;
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> completeSignupProfile({
    required String email,
    String? username,
    String? displayName,
    String? givenName,
    String? familyName,
    String? birthdate,
    String? musicProfile,
    String? bio,
    required bool newsletterOptIn,
    String? localeCode,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (auth == null || user == null) {
      throw StateError('No active account.');
    }
    if (!supportsRemoteProfileEdits) {
      throw StateError('App profile backend is not configured yet.');
    }
    if (_isLoading) {
      await (_refreshInFlight ?? Future<void>.value());
    }
    if (_isLoading) return;

    final safeEmail = email.trim().toLowerCase();
    final safeUsername = (username ?? '').trim().toLowerCase();
    final safeDisplayName = (displayName ?? '').trim();
    final safeGivenName = (givenName ?? '').trim();
    final safeFamilyName = (familyName ?? '').trim();
    final safeBirthdate = (birthdate ?? '').trim();
    final safeMusicProfile = (musicProfile ?? '').trim().toLowerCase();
    final safeBio = (bio ?? '').trim();
    final safeLocaleCode = (localeCode ?? '').trim();
    final acceptedAt = DateTime.now().toUtc();

    _isLoading = true;
    notifyListeners();

    try {
      final response = await auth.authorizedRequest(
        (token) => _httpClient
            .patch(
              _buildUri('/v1/users/me'),
              headers: <String, String>{
                'Authorization': 'Bearer $token',
                'Accept': 'application/json',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{
                if (safeDisplayName.isNotEmpty) 'display_name': safeDisplayName,
                if (safeUsername.isNotEmpty) 'username': safeUsername,
                if (safeGivenName.isNotEmpty) 'given_name': safeGivenName,
                if (safeFamilyName.isNotEmpty) 'family_name': safeFamilyName,
                'birthdate': safeBirthdate.isEmpty ? null : safeBirthdate,
                'music_profile':
                    safeMusicProfile.isEmpty ? null : safeMusicProfile,
                'bio': safeBio.isEmpty ? null : safeBio,
                'accepted_terms_version': LegalConfig.termsVersion,
                'accepted_privacy_version': LegalConfig.privacyVersion,
                'accepted_at': acceptedAt.toIso8601String(),
                'newsletter_opt_in': newsletterOptIn,
                'newsletter_opt_in_at':
                    newsletterOptIn ? acceptedAt.toIso8601String() : null,
                if (safeLocaleCode.isNotEmpty) 'locale_code': safeLocaleCode,
              }),
            )
            .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          throw StateError(
            'Session expired. Please sign in again and finish account setup.',
          );
        }
        throw StateError(
          _extractErrorMessage(
                response.body,
                fallback: 'Failed to finish creating your account.',
              ) ??
              'Failed to finish creating your account.',
        );
      }

      _current = _parseProfileResponse(response.body, fallbackUser: user);
      _syncAnalyticsProfile(_current);
      await _applyTelemetryPreferenceFromProfile(_current);
      await PrivacyPreferences.setProductEmailsEnabled(
        _current!.newsletterOptIn,
      );
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_pendingSignupConsentKey(safeEmail));
      _hasPendingSignupProfileSync = false;

      await _writeCachedProfile(user.userId, _current!);
      if (_current!.isSignupComplete) {
        unawaited(MarketingService.instance
            .completedSignup(user.provider.value, user.userId));
      }
    } catch (e) {
      _lastError = e.toString().replaceFirst('Bad state: ', '');
      _isInitialized = true;
      rethrow;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> markWelcomeOnboardingSeen() async {
    await stageWelcomeOnboardingSeen();
  }

  Future<void> stageLocalePreference({
    required String localeCode,
    bool syncImmediately = true,
  }) async {
    final auth = _auth;
    final user = auth?.signedInUser;
    final safeLocaleCode = localeCode.trim().toLowerCase();
    if (auth == null ||
        user == null ||
        safeLocaleCode.isEmpty ||
        !supportsRemoteProfileEdits) {
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_pendingLocaleSyncKey(user.userId), safeLocaleCode);

    final current = _current;
    if (current != null && current.localeCode != safeLocaleCode) {
      _current = AppUserSnapshot.fromJson(
        <String, dynamic>{
          ...current.toJson(),
          'locale_code': safeLocaleCode,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        fallbackAuthUser: user,
      );
      notifyListeners();
    }

    if (syncImmediately && auth.hasActiveSessionTokens) {
      unawaited(refresh(force: true));
    }
  }

  Future<bool> hasSeenWelcomeOnboardingLocally(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_welcomeSeenKey(userId)) ?? false;
  }

  Future<void> stageWelcomeOnboardingSeen() async {
    final auth = _auth;
    final user = auth?.signedInUser;
    final current = _current;
    if (auth == null || user == null || current == null) {
      return;
    }
    if (current.hasSeenWelcomeOnboarding) {
      return;
    }

    final nextProfile = AppUserSnapshot.fromJson(
      <String, dynamic>{
        ...current.toJson(),
        'onboarding_state': AppUserSnapshot.welcomeSeenState,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      fallbackAuthUser: user,
    );

    _current = nextProfile;
    _syncAnalyticsProfile(_current);
    _lastSyncedAtUtc = DateTime.now().toUtc();
    _lastError = null;
    _isInitialized = true;
    notifyListeners();
    await _writeCachedProfile(user.userId, nextProfile);
    await _writeWelcomeSeenFlag(user.userId, true);
  }

  Future<void> stageSignupConsents({
    required String email,
    String? username,
    String? displayName,
    String? givenName,
    String? familyName,
    String? birthdate,
    String? musicProfile,
    String? bio,
    required bool newsletterOptIn,
    String? localeCode,
    bool syncImmediately = true,
  }) async {
    final safeEmail = email.trim().toLowerCase();
    if (safeEmail.isEmpty) return;
    final safeUsername = (username ?? '').trim().toLowerCase();
    final safeDisplayName = (displayName ?? '').trim();
    final safeGivenName = (givenName ?? '').trim();
    final safeFamilyName = (familyName ?? '').trim();
    final safeBirthdate = (birthdate ?? '').trim();
    final safeMusicProfile = (musicProfile ?? '').trim().toLowerCase();
    final safeBio = (bio ?? '').trim();
    final safeLocaleCode = (localeCode ?? '').trim();

    final acceptedAt = DateTime.now().toUtc();
    final payload = <String, dynamic>{
      'email': safeEmail,
      'username': safeUsername.isEmpty ? null : safeUsername,
      'display_name': safeDisplayName.isEmpty ? null : safeDisplayName,
      'given_name': safeGivenName.isEmpty ? null : safeGivenName,
      'family_name': safeFamilyName.isEmpty ? null : safeFamilyName,
      'birthdate': safeBirthdate.isEmpty ? null : safeBirthdate,
      'music_profile': safeMusicProfile.isEmpty ? null : safeMusicProfile,
      'bio': safeBio.isEmpty ? null : safeBio,
      'accepted_terms_version': LegalConfig.termsVersion,
      'accepted_privacy_version': LegalConfig.privacyVersion,
      'accepted_at': acceptedAt.toIso8601String(),
      'newsletter_opt_in': newsletterOptIn,
      'newsletter_opt_in_at':
          newsletterOptIn ? acceptedAt.toIso8601String() : null,
      'locale_code': safeLocaleCode.isEmpty ? null : safeLocaleCode,
    };

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _pendingSignupConsentKey(safeEmail),
      jsonEncode(payload),
    );
    await PrivacyPreferences.setProductEmailsEnabled(newsletterOptIn);
    _hasPendingSignupProfileSync = true;
    notifyListeners();

    final auth = _auth;
    final currentUser = auth?.signedInUser;
    if (syncImmediately &&
        auth != null &&
        currentUser != null &&
        auth.hasActiveSessionTokens &&
        currentUser.email.trim().toLowerCase() == safeEmail) {
      unawaited(refresh(force: true));
    }
  }

  void beginPostSignInResolution() {
    if (_isResolvingPostSignIn) return;
    _isResolvingPostSignIn = true;
    notifyListeners();
  }

  void completePostSignInResolution() {
    if (!_isResolvingPostSignIn) return;
    _isResolvingPostSignIn = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _detachAuthListener();
    _httpClient.close();
    super.dispose();
  }

  bool get _isProfileStale {
    final synced = _lastSyncedAtUtc;
    if (synced == null) return true;
    final ttl = Duration(minutes: AppApiConfig.entitlementCacheTtlMinutes);
    return DateTime.now().toUtc().difference(synced) > ttl;
  }

  Uri _buildUri(String path) {
    final base = AppApiConfig.apiBaseUrl.trim();
    final normalizedBase =
        base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    return Uri.parse('$normalizedBase$normalizedPath');
  }

  AppUserSnapshot _parseProfileResponse(
    String rawBody, {
    required AuthUserProfile fallbackUser,
  }) {
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map) {
      throw const FormatException('User profile response shape is invalid.');
    }
    final json = decoded.map(
      (key, value) => MapEntry(key.toString(), value),
    );
    return AppUserSnapshot.fromJson(
      json,
      fallbackAuthUser: fallbackUser,
    );
  }

  String? _extractErrorMessage(
    String rawBody, {
    String? fallback,
  }) {
    try {
      final decoded = jsonDecode(rawBody);
      if (decoded is Map) {
        final message = decoded['error']?.toString().trim() ?? '';
        if (message.isNotEmpty) {
          final normalized = message.toLowerCase();
          if (normalized == 'unauthorized' ||
              normalized.contains('not authorized') ||
              normalized.contains('forbidden')) {
            return 'Session expired. Please sign in again.';
          }
          return message;
        }
      }
    } catch (_) {
      // Ignore parse failures and use fallback.
    }
    return fallback;
  }

  void _handleAuthStateChanged() {
    final auth = _auth;
    final user = auth?.signedInUser;
    if (user == null) {
      if (_boundUserId != null) {
        final previousUserId = _boundUserId!;
        _boundUserId = null;
        _boundSignature = null;
        _current = null;
        _syncAnalyticsProfile(null);
        _lastSyncedAtUtc = null;
        _lastError = null;
        _isInitialized = false;
        _hasPendingSignupProfileSync = false;
        _isResolvingPostSignIn = false;
        notifyListeners();
        unawaited(_clearCachedProfile(previousUserId));
      }
      return;
    }

    final signature = _signatureForUser(user);
    if (_boundUserId != user.userId) {
      _boundUserId = user.userId;
      _boundSignature = signature;
      _setFallbackFromAuth(user, notify: false);
      _lastSyncedAtUtc = null;
      _lastError = null;
      // Only a cached or server profile should satisfy the auth gate.
      // Raw auth-backed fallback data is enough to hydrate fields, but not
      // enough to decide whether required signup/profile completion is done.
      _isInitialized = false;
      // Reset in-flight signup/auth resolution markers when account context changes.
      _hasPendingSignupProfileSync = false;
      _isResolvingPostSignIn = false;
      notifyListeners();
      unawaited(
        _primeCachedProfile(user)
            .then(
              (_) => _loadPendingSignupProfileSyncFlag(user.email),
            )
            .then((_) => refresh(force: true)),
      );
      return;
    }

    if (_boundSignature != signature) {
      _boundSignature = signature;
      _setFallbackFromAuth(user, notify: false);
      // Signature drift can happen during auth transitions; avoid stale loading gates.
      _isResolvingPostSignIn = false;
      notifyListeners();
      unawaited(refresh(force: true));
      return;
    }

    if ((_current == null || _isProfileStale) && !_isLoading) {
      unawaited(refresh());
    }
  }

  Future<void> _writeCachedProfile(
    String userId,
    AppUserSnapshot profile,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _cacheKey(userId),
      jsonEncode(profile.toJson()),
    );
  }

  Future<void> _clearCachedProfile(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey(userId));
  }

  Future<bool> _primeCachedProfile(AuthUserProfile user) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey(user.userId));
      if (raw == null || raw.trim().isEmpty) {
        return false;
      }
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return false;
      }
      final data = decoded.map((key, value) => MapEntry(key.toString(), value));
      _current = AppUserSnapshot.fromJson(
        data,
        fallbackAuthUser: user,
      );
      _syncAnalyticsProfile(_current);
      await PrivacyPreferences.setProductEmailsEnabled(
        _current!.newsletterOptIn,
      );
      _lastSyncedAtUtc = DateTime.now().toUtc();
      _lastError = null;
      _isInitialized = true;
      notifyListeners();
      return true;
    } catch (_) {
      // Ignore cache parse failures and fall back to auth-backed data.
      return false;
    }
  }

  Future<void> _writeWelcomeSeenFlag(String userId, bool seen) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_welcomeSeenKey(userId), seen);
  }

  void _setFallbackFromAuth(
    AuthUserProfile user, {
    required bool notify,
  }) {
    final previous = _current;
    final mergedJson = <String, dynamic>{
      ...(previous?.toJson() ?? <String, dynamic>{}),
      'user_id': user.userId,
      'email': user.email,
      'display_name': user.displayName,
      'email_verified': user.emailVerified,
      'cognito_username': user.email,
      'auth_provider': user.provider.value,
      'created_at': (previous?.createdAt ?? user.createdAt.toUtc())
          .toUtc()
          .toIso8601String(),
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    };
    _current = AppUserSnapshot.fromJson(
      mergedJson,
      fallbackAuthUser: user,
    );
    _syncAnalyticsProfile(_current);
    _lastSyncedAtUtc = DateTime.now().toUtc();
    if (notify) {
      notifyListeners();
    }
  }

  String _signatureForUser(AuthUserProfile user) {
    return <String>[
      user.userId,
      user.email,
      user.provider.value,
      user.emailVerified.toString(),
    ].join('|');
  }

  String _cacheKey(String userId) => '$_prefsKeyPrefix.$userId';

  String _welcomeSeenKey(String userId) => '$_welcomeSeenKeyPrefix.$userId';

  String _pendingSignupConsentKey(String email) =>
      '$_pendingSignupConsentKeyPrefix.${email.trim().toLowerCase()}';

  String _pendingLocaleSyncKey(String userId) =>
      '$_pendingLocaleSyncKeyPrefix.$userId';

  Future<void> _loadPendingSignupProfileSyncFlag(String email) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _pendingSignupConsentKey(email);
    final raw = prefs.getString(key);
    final hasPending = raw != null && raw.trim().isNotEmpty;
    if (_hasPendingSignupProfileSync == hasPending) return;
    _hasPendingSignupProfileSync = hasPending;
    notifyListeners();
  }

  Future<AppUserSnapshot?> _syncPendingSignupConsent({
    required AuthUserProfile user,
    required AppUserSnapshot currentProfile,
  }) async {
    if (!supportsRemoteProfileEdits || _isSyncingPendingConsent) {
      return null;
    }
    final auth = _auth;
    if (auth == null || auth.signedInUser == null) {
      return null;
    }

    final prefs = await SharedPreferences.getInstance();
    final key = _pendingSignupConsentKey(user.email);
    final raw = prefs.getString(key);
    if (raw == null || raw.trim().isEmpty) {
      if (_hasPendingSignupProfileSync) {
        _hasPendingSignupProfileSync = false;
        notifyListeners();
      }
      return null;
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        return null;
      }
      final payload = decoded.map(
        (key, value) => MapEntry(key.toString(), value),
      );
      final safeEmail =
          (payload['email'] ?? '').toString().trim().toLowerCase();
      if (safeEmail != user.email.trim().toLowerCase()) {
        return null;
      }

      if (currentProfile.isSignupComplete) {
        await prefs.remove(key);
        if (_hasPendingSignupProfileSync) {
          _hasPendingSignupProfileSync = false;
          notifyListeners();
        }
        _lastError = null;
        return null;
      }

      final acceptedTermsVersion =
          (payload['accepted_terms_version'] ?? '').toString().trim();
      final acceptedPrivacyVersion =
          (payload['accepted_privacy_version'] ?? '').toString().trim();
      final acceptedAt = (payload['accepted_at'] ?? '').toString().trim();
      final displayName = (payload['display_name'] ?? '').toString().trim();
      final givenName = (payload['given_name'] ?? '').toString().trim();
      final familyName = (payload['family_name'] ?? '').toString().trim();
      final birthdate = (payload['birthdate'] ?? '').toString().trim();
      final musicProfile =
          (payload['music_profile'] ?? '').toString().trim().toLowerCase();
      final bio = (payload['bio'] ?? '').toString().trim();
      final username =
          (payload['username'] ?? '').toString().trim().toLowerCase();
      final newsletterOptIn = payload['newsletter_opt_in'] == true;
      final newsletterOptInAt =
          (payload['newsletter_opt_in_at'] ?? '').toString().trim();
      final localeCode = (payload['locale_code'] ?? '').toString().trim();

      final alreadySynced = currentProfile.acceptedTermsVersion ==
              acceptedTermsVersion &&
          ((currentProfile.displayName).trim() == displayName ||
              displayName.isEmpty) &&
          ((currentProfile.username ?? '').trim().toLowerCase() == username ||
              username.isEmpty) &&
          ((currentProfile.givenName ?? '').trim() == givenName ||
              givenName.isEmpty) &&
          ((currentProfile.familyName ?? '').trim() == familyName ||
              familyName.isEmpty) &&
          ((currentProfile.birthdate ?? '').trim() == birthdate ||
              birthdate.isEmpty) &&
          ((currentProfile.musicProfile ?? '').trim().toLowerCase() ==
                  musicProfile ||
              musicProfile.isEmpty) &&
          ((currentProfile.bio ?? '').trim() == bio || bio.isEmpty) &&
          currentProfile.acceptedPrivacyVersion == acceptedPrivacyVersion &&
          (currentProfile.acceptedAt?.toIso8601String() ?? '') == acceptedAt &&
          currentProfile.newsletterOptIn == newsletterOptIn &&
          (currentProfile.newsletterOptInAt?.toIso8601String() ?? '') ==
              newsletterOptInAt;
      if (alreadySynced) {
        await prefs.remove(key);
        _hasPendingSignupProfileSync = false;
        notifyListeners();
        return null;
      }

      _isSyncingPendingConsent = true;
      final response = await auth.authorizedRequest(
        (authedToken) => _httpClient
            .patch(
              _buildUri('/v1/users/me'),
              headers: <String, String>{
                'Authorization': 'Bearer $authedToken',
                'Accept': 'application/json',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{
                if (displayName.isNotEmpty) 'display_name': displayName,
                if (username.isNotEmpty) 'username': username,
                if (givenName.isNotEmpty) 'given_name': givenName,
                if (familyName.isNotEmpty) 'family_name': familyName,
                'birthdate': birthdate.isEmpty ? null : birthdate,
                'music_profile': musicProfile.isEmpty ? null : musicProfile,
                'bio': bio.isEmpty ? null : bio,
                'accepted_terms_version': acceptedTermsVersion,
                'accepted_privacy_version': acceptedPrivacyVersion,
                'accepted_at': acceptedAt,
                'newsletter_opt_in': newsletterOptIn,
                'newsletter_opt_in_at':
                    newsletterOptIn ? newsletterOptInAt : null,
                if (localeCode.isNotEmpty) 'locale_code': localeCode,
              }),
            )
            .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (response.statusCode == 401 || response.statusCode == 403) {
          _lastError =
              'Session expired. Please sign in again and finish account setup.';
          return null;
        }
        _lastError = _extractErrorMessage(
              response.body,
              fallback: 'Failed to finish creating your account.',
            ) ??
            'Failed to finish creating your account.';
        return null;
      }

      await prefs.remove(key);
      _hasPendingSignupProfileSync = false;
      _lastError = null;
      notifyListeners();
      return _parseProfileResponse(response.body, fallbackUser: user);
    } catch (_) {
      _hasPendingSignupProfileSync = true;
      return null;
    } finally {
      _isSyncingPendingConsent = false;
    }
  }

  Future<AppUserSnapshot?> _syncPendingLocalePreference({
    required AuthUserProfile user,
    required AppUserSnapshot currentProfile,
  }) async {
    if (!supportsRemoteProfileEdits || _isSyncingPendingLocale) {
      return null;
    }
    final auth = _auth;
    if (auth == null || auth.signedInUser == null) {
      return null;
    }

    final prefs = await SharedPreferences.getInstance();
    final key = _pendingLocaleSyncKey(user.userId);
    final localeCode = (prefs.getString(key) ?? '').trim().toLowerCase();
    if (localeCode.isEmpty) {
      return null;
    }
    if ((currentProfile.localeCode ?? '').trim().toLowerCase() == localeCode) {
      await prefs.remove(key);
      return null;
    }

    _isSyncingPendingLocale = true;
    try {
      final response = await auth.authorizedRequest(
        (authedToken) => _httpClient
            .patch(
              _buildUri('/v1/users/me'),
              headers: <String, String>{
                'Authorization': 'Bearer $authedToken',
                'Accept': 'application/json',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(<String, dynamic>{
                'locale_code': localeCode,
              }),
            )
            .timeout(Duration(seconds: AppApiConfig.requestTimeoutSeconds)),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }

      await prefs.remove(key);
      return _parseProfileResponse(response.body, fallbackUser: user);
    } catch (_) {
      return null;
    } finally {
      _isSyncingPendingLocale = false;
    }
  }

  void _syncAnalyticsProfile(AppUserSnapshot? profile) {
    AnalyticsService.instance.setMusicProfile(profile?.musicProfile);
  }

  Future<void> _applyTelemetryPreferenceFromProfile(
    AppUserSnapshot? profile,
  ) async {
    if (profile != null && !profile.commentTrainingEnabled) {
      await CommentTrainingConsent.setEnabled(false, accountId: profile.userId);
    }
    await _applyTelemetryPreference(
      enabled: profile?.telemetryEnabled ?? true,
    );
  }

  Future<void> _applyTelemetryPreference({
    required bool enabled,
  }) async {
    await PrivacyPreferences.setAnalyticsAndCrashDiagnosticsEnabled(enabled);
    await AnalyticsService.instance.setCollectionEnabled(enabled);
    await CrashReportingService.instance.setCollectionEnabled(enabled);
  }

  void _detachAuthListener() {
    final auth = _auth;
    final listener = _authListener;
    if (auth != null && listener != null) {
      auth.removeListener(listener);
    }
    _authListener = null;
  }
}
