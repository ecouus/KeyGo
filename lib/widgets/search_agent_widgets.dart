import 'package:flutter/material.dart';

/// A single, user-visible step in an agentic web-search run.
class SearchAgentStep {
  const SearchAgentStep({
    required this.title,
    this.detail,
    this.state = SearchAgentStepState.pending,
  });

  final String title;
  final String? detail;
  final SearchAgentStepState state;
}

enum SearchAgentStepState { pending, active, completed, failed }

/// How confidently the gathered sources support a generated answer.
enum EvidenceStrength { sufficient, partial, conflicting, unavailable }

/// A source used by the search agent to support an answer.
class SearchAgentCitation {
  const SearchAgentCitation({
    required this.title,
    required this.url,
    this.publisher,
    this.publishedAt,
    this.excerpt,
    this.isPreferredSource = false,
  });

  final String title;
  final String url;
  final String? publisher;
  final DateTime? publishedAt;
  final String? excerpt;
  final bool isPreferredSource;
}

/// A compact vertical timeline for explaining what the search agent is doing.
///
/// Feed it the current plan on every state update; completed steps stay visible
/// while the active step is highlighted.
class SearchAgentProgressTimeline extends StatelessWidget {
  const SearchAgentProgressTimeline({super.key, required this.steps});

  final List<SearchAgentStep> steps;

  @override
  Widget build(BuildContext context) {
    if (steps.isEmpty) return const SizedBox.shrink();

    final colors = Theme.of(context).colorScheme;
    SearchAgentStep? current;
    for (final step in steps) {
      if (step.state == SearchAgentStepState.failed) {
        current = step;
        break;
      }
      if (step.state == SearchAgentStepState.active) current ??= step;
    }
    final allCompleted = steps.every(
      (step) => step.state == SearchAgentStepState.completed,
    );
    current ??= allCompleted
        ? const SearchAgentStep(
            title: '搜索完成',
            detail: '已整理来源并生成答案',
            state: SearchAgentStepState.completed,
          )
        : steps.firstWhere(
            (step) => step.state == SearchAgentStepState.pending,
          );
    final color = switch (current.state) {
      SearchAgentStepState.active => const Color(0xFF2563EB),
      SearchAgentStepState.completed => const Color(0xFF16A34A),
      SearchAgentStepState.failed => colors.error,
      SearchAgentStepState.pending => colors.outline,
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colors.outlineVariant.withValues(alpha: 0.65),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 180),
          child: Row(
            key: ValueKey('${current.title}-${current.state.name}'),
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: current.state == SearchAgentStepState.active
                    ? CircularProgressIndicator(strokeWidth: 2.2, color: color)
                    : Icon(
                        current.state == SearchAgentStepState.failed
                            ? Icons.close
                            : current.state == SearchAgentStepState.completed
                            ? Icons.check_circle
                            : Icons.circle_outlined,
                        size: 18,
                        color: color,
                      ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: current.title,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      if (current.detail case final detail?)
                        TextSpan(
                          text: '  ·  $detail',
                          style: TextStyle(
                            fontWeight: FontWeight.w400,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class EvidenceStrengthBadge extends StatelessWidget {
  const EvidenceStrengthBadge({super.key, required this.strength});

  final EvidenceStrength strength;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (label, color, icon) = switch (strength) {
      EvidenceStrength.sufficient => (
        '多来源覆盖',
        const Color(0xFF15803D),
        Icons.verified,
      ),
      EvidenceStrength.partial => (
        '部分来源覆盖',
        const Color(0xFFB45309),
        Icons.info_outline,
      ),
      EvidenceStrength.conflicting => (
        '来源有分歧',
        const Color(0xFFC2410C),
        Icons.compare_arrows,
      ),
      EvidenceStrength.unavailable => (
        '未返回来源',
        colors.onSurfaceVariant,
        Icons.help_outline,
      ),
    };
    return Semantics(
      label: '来源覆盖情况：$label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(99),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: color),
            const SizedBox(width: 4),
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A source card that can sit below an answer or inside a source bottom sheet.
class SearchAgentCitationCard extends StatelessWidget {
  const SearchAgentCitationCard({
    super.key,
    required this.citation,
    this.onTap,
    this.trailing,
  });

  final SearchAgentCitation citation;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final caption = _citationCaption(citation);
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Ink(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: colors.outlineVariant.withValues(alpha: 0.8),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.language,
                  size: 17,
                  color: Color(0xFF2563EB),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            citation.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (citation.isPreferredSource) ...[
                          const SizedBox(width: 6),
                          const _PreferredSourceMark(),
                        ],
                      ],
                    ),
                    if (caption != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (citation.excerpt case final excerpt?) ...[
                      const SizedBox(height: 8),
                      Text(
                        excerpt,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 6),
                trailing!,
              ] else if (onTap != null) ...[
                const SizedBox(width: 6),
                Icon(
                  Icons.open_in_new,
                  size: 17,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  static String? _citationCaption(SearchAgentCitation citation) {
    final pieces = <String>[
      if (citation.publisher?.trim().isNotEmpty ?? false)
        citation.publisher!.trim(),
      if (citation.publishedAt case final publishedAt?)
        _formatDate(publishedAt),
    ];
    if (pieces.isNotEmpty) return pieces.join(' · ');
    final uri = Uri.tryParse(citation.url);
    return uri?.host.isNotEmpty == true ? uri!.host : null;
  }

  static String _formatDate(DateTime value) {
    return '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';
  }
}

class _PreferredSourceMark extends StatelessWidget {
  const _PreferredSourceMark();

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '用户优先信息源',
      child: Icon(
        Icons.star_rounded,
        size: 15,
        color: Theme.of(context).colorScheme.primary,
      ),
    );
  }
}

/// A titled collection of source cards, with a compact evidence-strength label.
class SearchAgentSourcesSection extends StatelessWidget {
  const SearchAgentSourcesSection({
    super.key,
    required this.citations,
    required this.strength,
    this.onCitationTap,
    this.title = '参考来源',
  });

  final List<SearchAgentCitation> citations;
  final EvidenceStrength strength;
  final ValueChanged<SearchAgentCitation>? onCitationTap;
  final String title;

  @override
  Widget build(BuildContext context) {
    if (citations.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            EvidenceStrengthBadge(strength: strength),
          ],
        ),
        const SizedBox(height: 10),
        for (final citation in citations) ...[
          SearchAgentCitationCard(
            citation: citation,
            onTap: onCitationTap == null
                ? null
                : () => onCitationTap!(citation),
          ),
          if (citation != citations.last) const SizedBox(height: 8),
        ],
      ],
    );
  }
}
