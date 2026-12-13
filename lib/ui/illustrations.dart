import 'package:prism_ui/icons/glyph.dart';
import 'package:prism_ui/null_status.dart';

import 'icons/app_glyphs.dart';

/// The illustrations of KeyGo's empty pages.
enum KeyGoIllustration implements Illustration {
  search,
  templates,
  history,
  conversations,
  tasks;

  @override
  Glyph get glyph => switch (this) {
    search => AppGlyphs.search,
    templates => AppGlyphs.layers,
    history => AppGlyphs.clock,
    conversations => AppGlyphs.sparkle,
    tasks => AppGlyphs.bolt,
  };

  @override
  bool get isError => false;
}
