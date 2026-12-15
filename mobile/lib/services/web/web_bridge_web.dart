import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'package:web/web.dart' as web;

class WebBridge {
  static bool get tripBannerAvailable => globalContext.has('toggleTripBanner');
  static bool get tripBannerEnabled => tripBannerAvailable &&
      globalContext.callMethod<JSBoolean>('tripBannerEnabled'.toJS).toDart;

  static Future<bool> toggleTripBanner() async {
    if (!tripBannerAvailable) return false;
    final result = await globalContext.callMethod<JSPromise<JSBoolean>>('toggleTripBanner'.toJS).toDart;
    return result.toDart;
  }

  static void setTripStatus(String text) {
    if (tripBannerAvailable) globalContext.callMethod<JSAny?>('setTripStatus'.toJS, text.toJS);
  }

  static JSObject? get _deviceMotion =>
      globalContext.getProperty<JSObject?>('DeviceMotionEvent'.toJS);

  /// iOS Safari 13+ only grants motion sensors after a user tap.
  static bool get motionPermissionRequired {
    final dme = _deviceMotion;
    return dme != null && dme.has('requestPermission');
  }

  /// Must be called from a user gesture handler.
  static Future<bool> requestMotionPermission() async {
    final dme = _deviceMotion;
    if (dme == null) return false;
    if (!dme.has('requestPermission')) return true;
    try {
      final result =
          await dme.callMethod<JSPromise<JSString>>('requestPermission'.toJS).toDart;
      return result.toDart == 'granted';
    } catch (_) {
      return false;
    }
  }

  static void onPageVisible(void Function() callback) {
    web.document.addEventListener(
      'visibilitychange',
      ((web.Event _) {
        if (web.document.visibilityState == 'visible') callback();
      }).toJS,
    );
  }

  static bool get pageVisible => web.document.visibilityState != 'hidden';

  /// Three short tones generated in the page, no audio file needed.
  static void playAlertTone() {
    try {
      final ctx = web.AudioContext();
      ctx.resume();
      final start = ctx.currentTime;
      for (var i = 0; i < 3; i++) {
        final osc = ctx.createOscillator();
        final gain = ctx.createGain();
        osc.type = 'sine';
        osc.frequency.value = 880;
        gain.gain.value = 0.25;
        osc.connect(gain);
        gain.connect(ctx.destination);
        final t = start + i * 0.5;
        osc.start(t);
        osc.stop(t + 0.3);
      }
    } catch (_) {
      // Audio blocked until the user interacts with the page.
    }
  }

  /// Opens the phone's share sheet (Web Share API). False when the browser has none or the
  /// person closed it, so the caller can copy the text instead.
  static Future<bool> shareText(String text) async {
    try {
      final nav = web.window.navigator as JSObject;
      if (!nav.has('share')) return false;
      final data = JSObject()..setProperty('text'.toJS, text.toJS);
      await nav.callMethod<JSPromise<JSAny?>>('share'.toJS, data).toDart;
      return true;
    } catch (_) {
      return false;
    }
  }

  static void vibrate(int milliseconds) {
    try {
      final nav = web.window.navigator as JSObject;
      if (nav.has('vibrate')) {
        nav.callMethod<JSAny?>('vibrate'.toJS, milliseconds.toJS);
      }
    } catch (_) {
      // Vibration not supported (for example iOS Safari).
    }
  }
}
