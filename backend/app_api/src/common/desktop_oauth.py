"""Windows authorization-code exchange. Never return provider tokens to the browser."""
from __future__ import annotations

import json
import re
import urllib.error
import urllib.parse
import urllib.request
from typing import Any

from . import config
from .secrets import get_parameter_string


def provider_config(provider: str) -> dict[str, Any]:
    # This sibling path fits the auth function's existing scoped SSM read policy.
    base = config.SOCIAL_AUTH_SECRET_PARAMETER_NAME.rsplit('/', 1)[0]
    if not base:
        raise ValueError('Desktop social sign-in is not configured.')
    values = json.loads(get_parameter_string(base + '/windows/social-auth'))
    value = values.get(provider) if isinstance(values, dict) else None
    if not isinstance(value, dict) or not value.get('client_id'):
        raise ValueError('Desktop social sign-in is not configured.')
    return value


def exchange_code(provider: str, payload: dict[str, Any]) -> tuple[dict[str, str], str]:
    if provider not in ('google', 'kakao'):
        raise ValueError('Unsupported desktop sign-in provider.')
    code = payload.get('desktop_authorization_code')
    redirect = payload.get('desktop_redirect_uri')
    if not isinstance(code, str) or not 1 <= len(code) <= 4096:
        raise ValueError('Desktop sign-in authorization code is invalid.')
    if not isinstance(redirect, str):
        raise ValueError('Desktop sign-in redirect is invalid.')
    uri = urllib.parse.urlsplit(redirect)
    try:
        port = uri.port
    except ValueError:
        port = None
    if (uri.scheme != 'http' or uri.hostname != '127.0.0.1'
            or uri.username is not None or uri.password is not None
            or port is None or not 1024 <= port <= 65535
            or uri.path != '/oauth/' + provider or uri.query or uri.fragment
            or redirect != f'http://127.0.0.1:{port}/oauth/{provider}'):
        raise ValueError('Desktop sign-in redirect is invalid.')
    if provider == 'kakao' and port != 43819:
        raise ValueError('Desktop sign-in redirect is invalid.')
    verifier = payload.get('desktop_code_verifier')
    if provider == 'google' and (not isinstance(verifier, str)
            or not re.fullmatch(r'[A-Za-z0-9._~-]{43,128}', verifier)):
        raise ValueError('Desktop sign-in proof key is invalid.')
    nonce = payload.get('desktop_nonce')
    if provider == 'google' and (not isinstance(nonce, str)
            or not re.fullmatch(r'[A-Za-z0-9_-]{43}', nonce)):
        raise ValueError('Desktop sign-in nonce is invalid.')
    settings = provider_config(provider)
    form = {
        'grant_type': 'authorization_code',
        'client_id': settings['client_id'],
        'code': code,
        'redirect_uri': redirect,
    }
    if settings.get('client_secret'):
        form['client_secret'] = settings['client_secret']
    if provider == 'google':
        form['code_verifier'] = verifier
    endpoint = ('https://oauth2.googleapis.com/token' if provider == 'google'
                else 'https://kauth.kakao.com/oauth/token')
    request = urllib.request.Request(endpoint,
        data=urllib.parse.urlencode(form).encode('utf-8'),
        headers={'Content-Type': 'application/x-www-form-urlencoded'}, method='POST')
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            raw = response.read(65537)
        if len(raw) > 65536:
            raise ValueError('Oversized provider response.')
        tokens = json.loads(raw)
        name = 'id_token' if provider == 'google' else 'access_token'
        if not isinstance(tokens, dict) or not isinstance(tokens.get(name), str) or not tokens[name]:
            raise ValueError('Missing provider token.')
    except (urllib.error.URLError, ValueError, UnicodeError) as exc:
        # Never expose provider errors, codes, secrets or tokens in API errors/logs.
        raise ValueError('Desktop sign-in could not be completed. Please try again.') from None
    return {name: tokens[name]}, str(settings['client_id'])
