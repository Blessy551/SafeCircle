import 'dart:async';
import 'package:google_fonts/google_fonts.dart';

/// The theme uses google_fonts; tests have no network, so they use the fallback font.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  GoogleFonts.config.allowRuntimeFetching = false;
  await testMain();
}
