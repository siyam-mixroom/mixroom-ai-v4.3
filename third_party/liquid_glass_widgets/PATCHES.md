# Local liquid_glass_widgets patch

Source: `liquid_glass_widgets` 1.6.1, published on pub.dev by
[sdegenaar/liquid_glass_widgets](https://github.com/sdegenaar/liquid_glass_widgets).
The upstream MIT license is preserved in `LICENSE`. Only the package's runtime
sources, shaders and manifest are included; examples and upstream test assets
are not required by the app.

## Menu activation accessibility

`lib/widgets/overlays/shared/glass_menu_internal.dart` routes pointer selection,
keyboard activation and semantics taps through one guarded activation method.
Previously, rebuilt menu items ignored their callbacks unless the menu was
scrollable, silently breaking Enter, Space and screen-reader activation in
natural-height menus. A per-open activation guard prevents the outer pointer
listener and inner gesture detector from dispatching the same action twice.
Disabled items and closing menus remain non-actionable, and callbacks that
unmount the menu do not attempt to update its disposed state.
Selection restores the opening control's focus before invoking the action, so
keyboard users can reopen the menu without losing their place. Actions that
open a dialog or navigate are free to establish their own focus afterward.

`lib/widgets/overlays/glass_menu_item.dart` adds an optional `onPointerTap`
dispatch hook, defaulting to the original `onTap`. Wrapped items retain the
native pointer listener for non-scrolling menus and the gesture detector for
scrolling menus, while keyboard/semantics always use the normal action. This
preserves the menu's 10px pointer-drag threshold (Flutter's tap slop is larger).
Existing callers and standalone items need no API changes.
The inner gesture detector excludes its duplicate semantics, and item semantics
are merged into one labeled action without repeating the title. `GlassFocusRegion`
remains the enabled accessible action, so its callback cannot be overridden by
the pointer-only handler during semantics merging. Subtitles/trailing labels and
focus state remain available to screen readers.

The menu activation repair does not change optical settings, menu dimensions,
selection/drag rules, app APIs, or animations. App regression coverage lives in
`test/glass_menu_accessibility_test.dart` and the existing auth/account/project
menu tests. Keep this patch when updating the library until an upstream version
passes that coverage; do not patch the developer's pub cache.

## Adaptive rendering and quality configuration

`AdaptiveLiquidGlassLayer` resolves the inherited quality ceiling before choosing
its path. Standard and Minimal use shape-clipped child renderers rather than a
full Premium layer around the group. Menu, sheet, and popover blend groups are
therefore restricted to Premium; popovers also use the adaptive layer. This
avoids extra captures, rectangular padding halos, and missing-geometry failures.

The setup wrapper forwards warm-up thresholds and the source-compatible
`degradeThresholdMultiplier` option. Configuration equality includes these
values. Initial/restored quality is bounded and applied before the first build;
callbacks from replaced adapters cannot overwrite a newer configuration.
Defaults remain upstream-compatible. The app's mobile-only 16 ms policy is in
`lib/helpers/app_glass_quality.dart`, with Standard as a ceiling, not a forced
tier. The existing cooldown and consecutive-window hysteresis remain in use.

## Backdrop reuse and Minimal frost

Nested Minimal controls reuse a visible, already-frosted ancestor without
reapplying its blur. Their tint, rim, clipping, and visibility remain intact.
Accessibility, zero-blur hosts, and native-view backdrops retain independent
fallbacks. Explicit, non-overlapping `BackdropGroup` inputs are also supported
by the native mobile Standard renderer and Minimal blur path; `OverlayPortal`
content is excluded from the shared input.

On Android, ordinary Minimal frost composes blur, tint, and saturation in their
existing order into one filter. On iOS, ordinary Minimal frost omits the extra
backdrop-saturation enhancement. This measured iPad tradeoff does not change
foreground colors, tint, opacity, rims, Standard materials, desktop materials,
accessibility fallback, or native-view fallback.

## Materialization and asymmetric shapes

Materialization content is faded/filtered once per scope, rather than again
inside every nested control. Independent scopes retain independent transitions.
Zero-sigma content filters are disabled while preserving the child subtree.
The lightweight renderer supports vertically asymmetric rounded rectangles in
both clipping and shader geometry, including square-bottom navigation surfaces.

The shader-paint diagnostic switch requires `GLASS_RENDER_DIAGNOSIS=true` and
has no effect in normal builds. Coverage includes the app's `glass_adaptive_*`,
`glass_nested_minimal`, `glass_android_standard_capture`,
`glass_materialize_filter`, and `glass_asymmetric_shape` tests. No shader assets
or public app workflows are replaced by these patches.
