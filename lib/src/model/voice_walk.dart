/// Sounding time of the events in a voice. Internal to the package.
library;

import 'events.dart';
import 'measure.dart';
import 'refs.dart';
import 'time.dart';
import 'views.dart';

/// An event or tuplet met by [_walk], with its sounding onset and duration
/// and the ids of the tuplets enclosing it, outermost first.
typedef _Step = ({
  VoiceItem item,
  Moment onset,
  Length duration,
  List<TupletId> tuplets,
});

/// The events and tuplets of [items] in pre-order, scaling by each tuplet's
/// ratio. Gaps are skipped.
Iterable<_Step> _walk(
  Iterable<VoiceItem> items,
  Moment start,
  Fraction scale,
  List<TupletId> tuplets,
) sync* {
  var at = start;
  for (final item in items) {
    final duration = item.span * scale;
    switch (item) {
      case Gap():
        break;
      case Event():
        yield (item: item, onset: at, duration: duration, tuplets: tuplets);
      case Tuplet(:final id, :final ratio, :final members):
        yield (item: item, onset: at, duration: duration, tuplets: tuplets);
        yield* _walk(members, at, scale * ratio.scale, [...tuplets, id]);
    }
    at += duration;
  }
}

/// [voice]'s events in time order, with sounding onsets and durations.
/// Descends into tuplets, scaling by each ratio. Gaps are skipped.
Iterable<TimedEvent> timedEvents(
  Voice voice, {
  required MeasureId measure,
  required StaffId staff,
}) sync* {
  for (final step in _walk(voice.items, Moment.zero, Fraction.one, const [])) {
    if (step.item case final Event event) {
      yield TimedEvent(
        ref: EventRef(measure: measure, staff: staff, id: event.id),
        voice: voice.slot,
        event: event,
        onset: step.onset,
        duration: step.duration,
        tuplets: step.tuplets,
      );
    }
  }
}

/// A tuplet of a voice with its sounding onset and length, and its nesting
/// depth (0 for an outermost tuplet).
typedef TimedTuplet = ({
  Tuplet tuplet,
  Moment onset,
  Length span,
  int depth,
});

/// What [timedEvents] gives for [voice], and its tuplets in pre-order, an
/// outer tuplet before the tuplets it holds, from one walk.
///
/// A measure view reads both lists whole, so it walks the voice once here
/// and builds neither lazily.
({List<TimedEvent> events, List<TimedTuplet> tuplets}) timedVoice(
  Voice voice, {
  required MeasureId measure,
  required StaffId staff,
}) {
  final events = <TimedEvent>[];
  final tuplets = <TimedTuplet>[];
  void walk(
    Iterable<VoiceItem> items,
    Moment start,
    Fraction scale,
    List<TupletId> enclosing,
  ) {
    var at = start;
    for (final item in items) {
      final duration = item.span * scale;
      switch (item) {
        case Gap():
          break;
        case Event():
          events.add(
            TimedEvent(
              ref: EventRef(measure: measure, staff: staff, id: item.id),
              voice: voice.slot,
              event: item,
              onset: at,
              duration: duration,
              tuplets: enclosing,
            ),
          );
        case Tuplet(:final id, :final ratio, :final members):
          tuplets.add(
            (
              tuplet: item,
              onset: at,
              span: duration,
              depth: enclosing.length,
            ),
          );
          walk(members, at, scale * ratio.scale, [...enclosing, id]);
      }
      at += duration;
    }
  }

  walk(voice.items, Moment.zero, Fraction.one, const []);
  return (events: events, tuplets: tuplets);
}

/// The event that opens [column] in [slot] of [staff]. Null when that voice
/// is absent or opens with a gap.
TimedEvent? openingEvent(MeasureColumn column, StaffId staff, VoiceSlot slot) {
  final voice = column.staff(staff).voice(slot);
  final first = voice == null
      ? null
      : timedEvents(voice, measure: column.id, staff: staff).firstOrNull;
  return first != null && first.onset.isZero ? first : null;
}
