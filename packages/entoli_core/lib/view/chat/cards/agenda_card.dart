import "package:flutter/material.dart";

import "../../../model/cards/agenda.dart";
import "../../../model/date_words.dart" show dayWord, timeOfDay;
import "../../../model/l10n/phrases.dart";
import "../../translation.dart";
import "card_frame.dart";
import "card_renderer.dart";

class AgendaRenderer extends CardRenderer<Agenda> {
  const AgendaRenderer() : super(Agenda.kindName, Agenda.from);

  @override
  Widget build(BuildContext context, Agenda data) => AgendaCard(data);
}

/// The events day by day, each day under its name.
class AgendaCard extends StatelessWidget {
  const AgendaCard(this.agenda, {super.key});

  final Agenda agenda;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final first = _dayOf(agenda.firstDay);
    final days = <DateTime, List<AgendaEvent>>{};
    for (final event in agenda.events) {
      final day = _dayOf(event.start);
      (days[day.isBefore(first) ? first : day] ??= []).add(event);
    }
    return CardFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (i, MapEntry(key: day, value: events))
              in days.entries.indexed) ...[
            if (i > 0) const CardRule(),
            Text(
              dayWord(day, DateTime.now(), context.tr),
              style: theme.textTheme.titleSmall,
            ),
            for (final event in events) _EventRow(event),
          ],
          if (agenda.more > 0) ...[
            const CardRule(),
            Text(
              context.tr(ViewPhrase.nMore, {"n": agenda.more}),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  static DateTime _dayOf(DateTime at) => DateTime(at.year, at.month, at.day);
}

/// One event: when, beside what and where.
class _EventRow extends StatelessWidget {
  const _EventRow(this.event);

  final AgendaEvent event;

  /// Room for "12:30 PM" in the glance face.
  static const _timeWidth = 72.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final location = event.location;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: _timeWidth,
            child: Text(
              event.allDay
                  ? context.tr(ViewPhrase.allDay)
                  : timeOfDay(event.start, context.tr),
              style: muted,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(event.title, style: theme.textTheme.bodyMedium),
                if (location != null && location.isNotEmpty)
                  Text(location, style: muted),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
