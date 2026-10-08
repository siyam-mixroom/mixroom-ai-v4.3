import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mixroom/helpers/app_glass_quality.dart';

// Benchmark-only adapter. The archived pre-revamp source uses an identity
// implementation because it has no liquid-glass quality policy.
Future<void> initializeComparisonMaterial() => LiquidGlassWidgets.initialize();

Widget wrapComparisonMaterial(Widget child) =>
    AppGlassQualityScope(child: child);

String comparisonEffectiveQuality(BuildContext context) =>
    GlassAdaptiveScopeData.maybeOf(context)?.effectiveQuality.name ?? 'unknown';
