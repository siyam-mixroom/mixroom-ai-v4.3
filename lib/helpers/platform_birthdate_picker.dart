import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/l10n/l10n.dart';

class PlatformBirthdatePicker {
  PlatformBirthdatePicker._();

  static Future<DateTime?> show({
    required BuildContext context,
    required DateTime initialDate,
    required DateTime firstDate,
    required DateTime lastDate,
    required String helpText,
  }) async {
    if (!context.mounted) return null;
    var selectedDate = initialDate;
    final viewportSize = MediaQuery.sizeOf(context);
    final horizontalInset = viewportSize.width < 600 ? 12.0 : 24.0;
    final verticalInset = viewportSize.height < 600 ? 12.0 : 24.0;
    final dialogWidth = math.min(
      420.0,
      math.max(0.0, viewportSize.width - (horizontalInset * 2)),
    );
    final dialogMaxHeight = math.max(
      0.0,
      viewportSize.height - (verticalInset * 2),
    );

    return showDialog<DateTime>(
      context: context,
      barrierDismissible: false,
      barrierColor: const Color.fromRGBO(0, 0, 0, 0.54),
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final baseTheme = Theme.of(dialogContext);
          final colorScheme = baseTheme.colorScheme.copyWith(
            brightness: Brightness.dark,
            primary: const Color(0xFF0A84FF),
            onPrimary: const Color(0xFFF4F4F4),
            surface: Colors.transparent,
            onSurface: const Color(0xFFF4F4F4),
          );
          return Dialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: horizontalInset,
              vertical: verticalInset,
            ),
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: dialogWidth,
                maxHeight: dialogMaxHeight,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: const [
                    BoxShadow(
                      color: Color.fromRGBO(0, 0, 0, 0.35),
                      blurRadius: 24,
                      spreadRadius: 8,
                    ),
                  ],
                ),
                child: GlassContainer(
                  useOwnLayer: true,
                  quality: GlassQuality.standard,
                  clipBehavior: Clip.antiAlias,
                  shape: const LiquidRoundedRectangle(
                    borderRadius: 28,
                    side: BorderSide(
                      color: Color.fromRGBO(244, 244, 244, 0.18),
                    ),
                  ),
                  settings: const LiquidGlassSettings(
                    glassColor: Color.fromRGBO(30, 55, 75, 0.78),
                  ),
                  child: SingleChildScrollView(
                    primary: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            helpText,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFamily: 'Pretendard',
                              color: Color(0xFFF4F4F4),
                              fontSize: 18,
                              height: 22 / 18,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Theme(
                            data: baseTheme.copyWith(
                              colorScheme: colorScheme,
                              canvasColor: Colors.transparent,
                              datePickerTheme: const DatePickerThemeData(
                                backgroundColor: Colors.transparent,
                                surfaceTintColor: Colors.transparent,
                                headerBackgroundColor: Colors.transparent,
                                headerForegroundColor: Color(0xFFF4F4F4),
                                dividerColor: Color.fromRGBO(
                                  244,
                                  244,
                                  244,
                                  0.14,
                                ),
                                dayForegroundColor: WidgetStatePropertyAll(
                                  Color(0xFFF4F4F4),
                                ),
                                todayForegroundColor: WidgetStatePropertyAll(
                                  Color(0xFFF4F4F4),
                                ),
                                todayBorder: BorderSide(
                                  color: Color.fromRGBO(244, 244, 244, 0.50),
                                ),
                                yearForegroundColor: WidgetStatePropertyAll(
                                  Color(0xFFF4F4F4),
                                ),
                              ),
                            ),
                            child: SizedBox(
                              width: double.infinity,
                              height: 330,
                              child: CalendarDatePicker(
                                initialDate: selectedDate,
                                firstDate: firstDate,
                                lastDate: lastDate,
                                onDateChanged: (nextDate) {
                                  setDialogState(() => selectedDate = nextDate);
                                },
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: GlassButton.custom(
                                  onTap: () =>
                                      Navigator.of(dialogContext).pop(),
                                  height: 44,
                                  quality: GlassQuality.standard,
                                  style: GlassButtonStyle.filled,
                                  shape: const LiquidRoundedRectangle(
                                    borderRadius: 22,
                                  ),
                                  settings: const LiquidGlassSettings(
                                    glassColor: Color.fromRGBO(
                                      244,
                                      244,
                                      244,
                                      0.20,
                                    ),
                                  ),
                                  child: Text(
                                    L10n.translate(dialogContext, 'Cancel'),
                                    style: const TextStyle(
                                      fontFamily: 'Pretendard',
                                      color: Color(0xFFF4F4F4),
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: GlassButton.custom(
                                  onTap: () =>
                                      Navigator.of(dialogContext)
                                          .pop<DateTime>(selectedDate),
                                  height: 44,
                                  quality: GlassQuality.standard,
                                  style: GlassButtonStyle.filled,
                                  shape: const LiquidRoundedRectangle(
                                    borderRadius: 22,
                                  ),
                                  settings: const LiquidGlassSettings(
                                    glassColor: Color.fromRGBO(
                                      0,
                                      149,
                                      255,
                                      0.60,
                                    ),
                                  ),
                                  child: Text(
                                    L10n.translate(dialogContext, 'Done'),
                                    style: const TextStyle(
                                      fontFamily: 'Pretendard',
                                      color: Color(0xFFF4F4F4),
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
