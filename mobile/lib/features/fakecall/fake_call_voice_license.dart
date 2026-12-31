import 'package:flutter/foundation.dart';

/// Credits the model that made the clips in assets/sounds/call on the app's licences page.
void registerFakeCallVoiceLicense() {
  LicenseRegistry.addLicense(
    () => Stream.value(
      const LicenseEntryWithLineBreaks(
        ['Fake call voices (Qwen3-TTS)'],
        'The fake call voices are computer generated with Qwen3-TTS.\n\n'
        'Copyright 2026 Alibaba Cloud\n\n'
        'Licensed under the Apache License, Version 2.0:\n\n'
        'https://www.apache.org/licenses/LICENSE-2.0',
      ),
    ),
  );
}
