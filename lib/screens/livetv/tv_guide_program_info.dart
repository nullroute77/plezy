import 'package:flutter/material.dart';

import '../../i18n/strings.g.dart';
import '../../models/livetv_channel.dart';
import '../../models/livetv_program.dart';
import '../../utils/content_utils.dart';
import '../../utils/formatters.dart';
import '../../utils/text_measure_cache.dart';
import 'livetv_styles.dart';

/// Read-only details for the airing highlighted in the TV guide.
class TvGuideProgramInfo extends StatelessWidget {
  const TvGuideProgramInfo({super.key, required this.channel, required this.program, required this.now});

  final LiveTvChannel? channel;
  final LiveTvProgram? program;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final airing = program;
    final season = airing?.parentIndex;
    final episode = airing?.index;
    final number = [if (season != null) 'S$season', if (episode != null) 'E$episode'].join();
    final subtitle = [if (number.isNotEmpty) number, ?airing?.guideSubtitle].join(' ');
    final start = airing?.startTime;
    final end = airing?.endTime;
    final rating = formatContentRating(airing?.contentRating?.trim());
    final is24Hour = MediaQuery.alwaysUse24HourFormatOf(context);
    final metadata = toBulletedString([
      if (channel != null && airing != null) channel!.displayName,
      if (start != null && end != null)
        '${formatClockTime(start, is24Hour: is24Hour)} – ${formatClockTime(end, is24Hour: is24Hour)}',
      if (rating.isNotEmpty) rating,
      if (start != null && end != null && !now.isBefore(start) && now.isBefore(end))
        t.discover.minutesLeft(minutes: (end.difference(now).inMicroseconds / Duration.microsecondsPerMinute).ceil()),
    ]);
    final title = airing?.guideTitle ?? channel?.displayName ?? t.liveTv.guide;
    final summary = airing == null ? t.liveTv.noPrograms : airing.summary?.trim() ?? '';
    final theme = Theme.of(context);
    final premiere = airing?.premiere == true;

    return ExcludeFocus(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 24, 8),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScaler = MediaQuery.textScalerOf(context);
            final textDirection = Directionality.of(context);
            final titleStyle = theme.textTheme.headlineMedium!.copyWith(fontWeight: FontWeight.w600);
            final subtitleStyle = theme.textTheme.titleMedium!;
            final metadataStyle = theme.textTheme.bodyMedium!;
            final summaryStyle = theme.textTheme.bodyLarge!;
            Size measure(String text, TextStyle style) =>
                cachedSingleLineTextSize(text, style: style, textScaler: textScaler, textDirection: textDirection);

            final titleSize = measure(title, titleStyle);
            final badgeWidth = premiere ? measure(t.liveTv.premiereBadge, theme.textTheme.labelSmall!).width + 32 : 0;
            final summaryLineHeight = summary.isEmpty ? 0.0 : measure(summary, summaryStyle).height;
            final summaryReserve = summaryLineHeight > 0 ? summaryLineHeight + 8 : 0;
            final titleLines =
                titleSize.width + badgeWidth > constraints.maxWidth &&
                    constraints.maxHeight >= titleSize.height * 2 + summaryReserve
                ? 2
                : 1;
            var remaining = constraints.maxHeight - titleSize.height * titleLines;
            final subtitleHeight = measure(subtitle, subtitleStyle).height + 4;
            final showSubtitle = subtitle.isNotEmpty && remaining >= subtitleHeight + summaryReserve;
            if (showSubtitle) remaining -= subtitleHeight;
            final metadataHeight = measure(metadata, metadataStyle).height + 4;
            final showMetadata = metadata.isNotEmpty && remaining >= metadataHeight + summaryReserve;
            if (showMetadata) remaining -= metadataHeight;
            final summaryLines = summary.isEmpty || summaryLineHeight == 0
                ? 0
                : ((remaining - 8) / summaryLineHeight).floor().clamp(0, 3);

            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(title, style: titleStyle, maxLines: titleLines, overflow: TextOverflow.ellipsis),
                        ),
                        if (premiere) ...[
                          const SizedBox(width: 12),
                          StatusPill(label: t.liveTv.premiereBadge, color: theme.colorScheme.primary),
                        ],
                      ],
                    ),
                  ),
                  if (showSubtitle) ...[
                    const SizedBox(height: 4),
                    Text(subtitle, style: subtitleStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                  if (showMetadata) ...[
                    const SizedBox(height: 4),
                    Text(metadata, style: metadataStyle, maxLines: 1, overflow: TextOverflow.ellipsis),
                  ],
                  if (summaryLines > 0) ...[
                    const SizedBox(height: 8),
                    Text(summary, style: summaryStyle, maxLines: summaryLines, overflow: TextOverflow.ellipsis),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
