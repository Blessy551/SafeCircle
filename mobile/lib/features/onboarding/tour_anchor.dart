import 'package:flutter/widgets.dart';

/// The parts of the app the guided tour points at, in tour order.
enum TourStop { home, trip, sos, circles, places, settings, alerts }

class TourStepCopy {
  final String title;
  final String body;

  const TourStepCopy(this.title, this.body);
}

const tourCopy = <TourStop, TourStepCopy>{
  TourStop.home: TourStepCopy(
    'This is Home',
    'Your trip, the people in your circles and a live map, all on one page.',
  ),
  TourStop.trip: TourStepCopy(
    'Start a trip',
    'Tell us where you are going. Your circle sees your route live until you arrive, and the app checks in with you on the way.',
  ),
  TourStop.sos: TourStepCopy(
    'SOS is always here',
    'Tap SOS if you need help. After a short countdown your circle gets your location. Only your PIN can cancel it.',
  ),
  TourStop.circles: TourStepCopy(
    'Your circles',
    'Add the people who look out for you, and follow their trips when they travel.',
  ),
  TourStop.places: TourStepCopy(
    'Safe places nearby',
    'Find police, hospitals and open shops around you, with directions.',
  ),
  TourStop.settings: TourStepCopy(
    'Settings',
    'Set your safe PIN and duress PIN, turn on shake for SOS, and take this tour again any time.',
  ),
  TourStop.alerts: TourStepCopy(
    'Alerts',
    'Check-ins, arrivals and SOS alerts from your circle show up here.',
  ),
};

/// Marks a widget as a stop on the guided tour. It adds nothing to layout or semantics;
/// the tour reads its position on screen while it is mounted.
class TourAnchor extends StatefulWidget {
  final TourStop stop;
  final Widget child;

  const TourAnchor({super.key, required this.stop, required this.child});

  static final Map<TourStop, _TourAnchorState> _mounted = {};

  /// Where [stop] is drawn, in the coordinates of [ancestor], or null when it is not on screen.
  static Rect? rectOf(TourStop stop, RenderBox ancestor) {
    final box = _mounted[stop]?.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize || box.size.isEmpty) return null;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: ancestor);
    return topLeft & box.size;
  }

  @override
  State<TourAnchor> createState() => _TourAnchorState();
}

class _TourAnchorState extends State<TourAnchor> {
  @override
  void initState() {
    super.initState();
    TourAnchor._mounted[widget.stop] = this;
  }

  @override
  void didUpdateWidget(TourAnchor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stop != widget.stop) {
      if (TourAnchor._mounted[oldWidget.stop] == this) TourAnchor._mounted.remove(oldWidget.stop);
      TourAnchor._mounted[widget.stop] = this;
    }
  }

  @override
  void dispose() {
    if (TourAnchor._mounted[widget.stop] == this) TourAnchor._mounted.remove(widget.stop);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
