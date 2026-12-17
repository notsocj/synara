import type { ClaudeCacheObservation } from "@synara/contracts";
import { assessClaudeCache } from "@synara/shared/claudeCache";
import { formatContextWindowTokens } from "~/lib/contextWindow";
import { t, useTranslation } from "~/i18n";

export function ClaudeCacheDetails({
  observation,
  nowMs,
}: {
  observation: ClaudeCacheObservation | undefined;
  nowMs: number;
}) {
  const { t } = useTranslation();

  const assessment = assessClaudeCache(observation, nowMs);
  const label =
    assessment.state === "likely-warm"
      ? t("chat:likelyWarm")
      : assessment.state === "likely-expired"
        ? t("chat:likelyExpired")
        : t("common:common_unknown");
  const usage = observation?.lastRequest;
  const stateDot =
    assessment.state === "likely-warm"
      ? "bg-success"
      : assessment.state === "likely-expired"
        ? "bg-warning"
        : "bg-muted-foreground/50";
  const lifetime =
    observation?.ttlSeconds !== undefined
      ? `${
          observation.partialTtlSeconds !== undefined
            ? t("chat:to2", { value0: formatCacheDuration(observation.partialTtlSeconds) })
            : ""
        }${formatCacheDuration(observation.ttlSeconds)}`
      : null;
  // Last request split into cache read / written / uncached, drawn as one stacked bar.
  const segments = usage
    ? [
        {
          key: "read",
          label: t("chat:cacheReadShort"),
          title: t("chat:lastRequestCacheRead"),
          value: usage.cacheReadInputTokens,
          tone: "bg-foreground/80",
        },
        {
          key: "written",
          label: t("chat:cacheWrittenShort"),
          title: t("chat:cacheWritten"),
          value: usage.cacheCreationInputTokens,
          tone: "bg-foreground/45",
        },
        {
          key: "uncached",
          label: t("chat:cacheUncachedShort"),
          title: t("chat:inputOutsideCache"),
          value: usage.inputTokens,
          tone: "bg-warning",
        },
      ]
    : [];
  const segmentTotal = segments.reduce((sum, segment) => sum + (segment.value ?? 0), 0);

  return (
    <section
      className="space-y-1.5 border-t border-[color:var(--color-border-light)] pt-2 text-ui-xs leading-snug text-muted-foreground"
      title={t("chat:cacheStateIsEstimatedItDoesNotMeasureYour")}
    >
      <div className="flex items-center justify-between gap-3">
        <span className="text-ui-sm font-medium text-foreground">
          {t("chat:claudePromptCacheShort")}
        </span>
        <span className="flex items-center gap-1.5 text-foreground">
          <span aria-hidden="true" className={`size-1.5 rounded-full ${stateDot}`} />
          {label}
        </span>
      </div>
      {segmentTotal > 0 ? (
        <div className="flex h-1.5 gap-px overflow-hidden rounded-full bg-[var(--color-text-foreground-tertiary)]/30">
          {segments.map((segment) =>
            (segment.value ?? 0) > 0 ? (
              <div
                key={segment.key}
                className={`h-full ${segment.tone}`}
                // Floor tiny segments at 2% so a non-zero slice stays visible.
                style={{ flexGrow: Math.max((segment.value ?? 0) / segmentTotal, 0.02) }}
              />
            ) : null,
          )}
        </div>
      ) : null}
      {usage ? (
        <ul className="flex flex-wrap gap-x-3 gap-y-0.5">
          {segments.map((segment) => (
            <li
              key={segment.key}
              className="flex items-center gap-1"
              title={`${segment.title}: ${formatCacheTokens(segment.value)}`}
            >
              <span aria-hidden="true" className={`size-1.5 rounded-[2px] ${segment.tone}`} />
              {segment.label}
              <span className="tabular-nums text-foreground">
                {segment.value === undefined ? "–" : formatContextWindowTokens(segment.value)}
              </span>
            </li>
          ))}
        </ul>
      ) : null}
      <dl className="grid grid-cols-[1fr_auto] gap-x-4 gap-y-1">
        <dt>{t("chat:cacheLifetimeShort")}</dt>
        <dd
          className="text-right tabular-nums text-foreground"
          title={lifetime === null ? t("chat:cacheLifetimeIsUnavailable") : undefined}
        >
          {lifetime ?? "–"}
        </dd>
        {assessment.idleSeconds !== undefined ? (
          <>
            <dt>{t("chat:lastResponseShort")}</dt>
            <dd className="text-right tabular-nums text-foreground">
              {t("chat:durationAgo", { duration: formatCacheDuration(assessment.idleSeconds) })}
            </dd>
          </>
        ) : null}
      </dl>
      {assessment.state === "likely-expired" && observation?.contextTokens !== undefined ? (
        <p>
          {t("chat:theNextRequestMayReprocessAbout")}{" "}
          {formatContextWindowTokens(observation.contextTokens)} {t("chat:tokens2")}
        </p>
      ) : null}
    </section>
  );
}

function formatCacheTokens(value: number | undefined): string {
  return value === undefined
    ? t("chat:providerModelPicker_unavailable")
    : t("chat:tokens3", { count: formatContextWindowTokens(value) });
}

export function formatCacheDuration(seconds: number): string {
  if (seconds < 60) return t("chat:lessThanAMinute");
  const minutes = Math.floor(seconds / 60);
  if (minutes < 60) return t("chat:cacheDurationMinutes", { count: minutes });
  const hours = Math.floor(minutes / 60);
  const remainingMinutes = minutes % 60;
  return remainingMinutes > 0
    ? t("chat:cacheDurationHoursMinutes", { count: hours, minutes: remainingMinutes })
    : t("chat:cacheDurationHours", { count: hours });
}
