# GPL-3.0 components

Upstream maintainer: chen08209 and the original contributors.
Source repository: https://github.com/chen08209/FlClash (now https://github.com/concord-net/FlClash; UI components extracted to https://github.com/chen08209/prism_ui)
Synchronized release: v0.9.2
Revision: `7fd417fb9a9a277c6a9339a8ac87f907df7c25f7`

`lib/ui/glass/liquid_glass.dart`, `liquid_glass_capture.dart`,
`navigation_dock.dart`, `popup.dart`, `motion.dart`, `goo.dart`, `switch.dart`,
`button_hover.dart`, `search_motion.dart`, and `shaders/liquid_glass.frag` are adapted from
the upstream repository, copyright its respective contributors, under GPL-3.0.
The full upstream license is in this directory's `LICENSE`.

Changes: imports point to Flutter Material and mecard's `compat.dart`;
navigation destinations use Material icons. The glass rendering, shader,
capture pipeline and spring animations retain the upstream implementation.
The superellipse scene clip explicitly supplies `Clip.antiAlias`, required
by this Flutter SDK's Web interface.
The v0.9.2 synchronization includes grouped glass captures and goo outlines,
held frosted captures and glass-aware modal veils, popup return motion and
subtitle sections, pointer hover lift and toolbar marks, the custom switch,
and the scaffold's interruptible search spring and staged element timing.
Switch rows retain mecard's grouped ListTile layout. Search motion is
fitted to its separate search button and keeps existing filtering and focus
behavior. Local reduced-motion handling replaces spring overshoot, press lift,
droplet morphing and hover travel with brief, non-overshooting fades and glides.
The search field and cancel control share one GooSurface; their GooPanes
follow ElasticPress bounds to paint joined liquid outlines while held or
dragged. Cancel placement and growth follow upstream _BarSearch, with local
toolbar geometry and typography retained. Pill controls inside a shared
surface delegate their fill to it instead of drawing independent glass.
Dark surface tones follow the upstream 15/21/27 hierarchy and 97 text tone;
pure-black mode shifts the surface levels together and preserves seed hues.
`compat.dart` includes the corresponding color and surface helpers adapted
from upstream `lib/ui/color.dart` and `lib/ui/surface.dart`.
The appearance page follows the upstream preview and choice layout.
Popup menus retain upstream anchor morphing, spring timing, source capture,
slide-to-pick and value transitions. mecard adapts typography, icons and
surface colors to its theme; elevated sheet themes are not used here.
Tint opacity and background blur remain configurable through the shared glass
scope, anchored at the default setting so docks (`pill`), buttons/controls
(`regular` and `tinted`), popup menus (`menu`), and alerts (`alert`) keep the
upstream calibrated optical parameters by default and scale proportionally when
adjusted. The non-shader fallback (`_drawFrost`) approximates the shader's
side-weighted hairline and focused top/bottom rim highlights for CanvasKit/Web.
Lifted lenses retain their clear optical layer so labels remain readable.
`lib/ui/glass/floating_header.dart` adapts `lib/ui/sheet_header.dart` at
the previous revision `8d4f9744948751f1273fe871e1d05276fac09b0e`;
it retains the eight-step eased scrim, 0.9 top opacity
and the scaffold's 16 dp overhang. mecard's `_GlassGroup` follows
`lib/ui/button.dart`'s `TonalButtonGroup`: one outer elastic press and one
pressed glass pane shared by all actions; theme adapters use local controls.
The navigation bar also provides a text-only mode for segmented controls;
it retains the same lens, pointer tracking, glow, refraction and springs.
Text-only rows use equal spacing and support an unselected row when large
text wraps a control. Reduced-motion mode disables swell, lens lift, jelly
stretch and parallax while retaining a brief critically damped lens glide.

`lib/ui/glass/dialog.dart` adapts `lib/ui/dialog.dart` at the synchronized release:
alert glass, rim and shadows, the 404 ms spring entry, glass-aware fading,
fade-only dismissal, and elastic panel presses. mecard retains its own
update/download/install workflow, connects the pane to shared appearance
preferences, and switches dialogs to a brief fade-only transition in
reduced-motion mode.
The about page in `lib/ui/support.dart` retains the previous revision's
`lib/views/about.dart` layout:
96 dp logo, compact matching pills, typography, spacing and grouped links;
content and actions are adapted to mecard.

Mecard adds a selectable liquid_glass_widgets rendering path to the shared panes,
controls, navigation, menus and dialogs. The original rendering path remains
available. The optional package's upstream notices are bundled separately.

mecard is licensed as a whole under GPL-3.0 (see the root `LICENSE`). These
adapted components remain GPL-3.0 with upstream copyright and modification
notices preserved. Distributed application binaries, including APKs, are
provided under GPL-3.0 with the corresponding complete source and build files;
other third-party copyright and license notices (such as `py-fsrs` under MIT)
remain in force for their respective portions.
