import {
  type ContextWindowSnapshot,
  deriveContextWindowMeterDisplay,
  formatContextWindowTokens,
  formatCostUsd,
} from "~/lib/contextWindow";
import { useState } from "react";
import { useNowMs } from "~/hooks/useNowMs";
import { Popover, PopoverPopup, PopoverTrigger } from "../ui/popover";
import { ClaudeCacheDetails } from "./ClaudeCacheDetails";
import { Button } from "../ui/button";
import { useTranslation } from "~/i18n";

export function ContextWindowMeter(props: {
  usage: ContextWindowSnapshot;
  cumulativeCostUsd?: number | null | undefined;
  activeWindowLabel?: string | null | undefined;
  pendingWindowLabel?: string | null | undefined;
  showClaudeCache?: boolean;
  onOpenChange?: (open: boolean) => void;
  compactAction?: {
    disabledReason: string | null;
    isSubmitting: boolean;
    onCompact: () => Promise<boolean>;
  };
}) {
  const { t } = useTranslation();

  const { usage, cumulativeCostUsd, activeWindowLabel, pendingWindowLabel } = props;
  const [open, setOpen] = useState(false);
  const nowMs = useNowMs(open && usage.claudeCache != null, 10_000);
  const display = deriveContextWindowMeterDisplay(usage);
  const radius = 6;
  const circumference = 2 * Math.PI * radius;
  const dashOffset = circumference - (display.normalizedPercentage / 100) * circumference;
  const showProcessed =
    (usage.totalProcessedTokens ?? null) !== null &&
    (usage.totalProcessedTokens ?? 0) > usage.usedTokens;
  const hasCost = cumulativeCostUsd !== null && cumulativeCostUsd !== undefined;

  return (
    <Popover
      open={open}
      onOpenChange={(nextOpen) => {
        setOpen(nextOpen);
        props.onOpenChange?.(nextOpen);
      }}
    >
      <PopoverTrigger
        openOnHover
        delay={150}
        closeDelay={0}
        render={
          <button
            type="button"
            className="group inline-flex shrink-0 items-center justify-center rounded-full p-0.5 transition-opacity hover:opacity-80"
            aria-label={display.ariaLabel}
          >
            <span className="relative flex h-4 w-4 items-center justify-center">
              <svg
                viewBox="0 0 16 16"
                className="-rotate-90 absolute inset-0 h-full w-full transform-gpu"
                aria-hidden="true"
              >
                <circle
                  cx="8"
                  cy="8"
                  r={radius}
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2"
                  className="text-[var(--color-text-foreground-tertiary)] dark:text-[var(--color-text-foreground-tertiary)]"
                />
                <circle
                  cx="8"
                  cy="8"
                  r={radius}
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2"
                  strokeLinecap="round"
                  strokeDasharray={circumference}
                  strokeDashoffset={dashOffset}
                  className="text-primary transition-[stroke-dashoffset] duration-500 ease-out motion-reduce:transition-none dark:text-[var(--color-text-foreground)]"
                />
              </svg>
            </span>
          </button>
        }
      />
      <PopoverPopup tooltipStyle side="top" align="end" className="w-64 max-w-none px-3 py-2.5">
        <div className="space-y-2.5 text-ui-xs leading-snug text-muted-foreground">
          {/* Headline: label, percentage, and one bar for used vs. limit. */}
          <section className="space-y-1.5">
            <div className="flex items-baseline justify-between gap-3">
              <span className="text-ui-sm font-medium text-foreground">
                {t("chat:sessionStatus_contextWindow")}
              </span>
              <span className="text-ui-sm font-medium tabular-nums text-foreground">
                {display.usedPercentageLabel ?? display.tokenUsageLabel}
              </span>
            </div>
            {display.usedPercentageLabel ? (
              <UsageBar percentage={display.normalizedPercentage} />
            ) : null}
            <div className="flex items-baseline justify-between gap-3">
              <span className="tabular-nums">
                {display.hasReliableTokenRatio && usage.maxTokens !== null
                  ? `${display.tokenUsageLabel} / ${formatContextWindowTokens(usage.maxTokens)} ${t("chat:tokens")}`
                  : `${display.tokenUsageLabel} ${t("chat:tokensUsedSoFar")}`}
              </span>
              {props.showClaudeCache && activeWindowLabel ? (
                <span className="truncate" title={t("chat:theSessionSAutoCompactTargetCanBeLower")}>
                  {t("chat:autoCompactTarget")} {activeWindowLabel}
                </span>
              ) : null}
            </div>
            {pendingWindowLabel ? (
              <div>
                {t("chat:sessionStatus_currentSessionLabel")}{" "}
                {activeWindowLabel ?? t("common:common_unknown")} ·{" "}
                {t("chat:sessionStatus_nextTurn")} {pendingWindowLabel}
              </div>
            ) : null}
            {usage.compactsAutomatically ? (
              <div>{t("chat:automaticallyCompactsItsContextWhenNeeded")}</div>
            ) : null}
          </section>

          {showProcessed || hasCost ? (
            <dl className="grid grid-cols-[1fr_auto] gap-x-4 gap-y-1 border-t border-[color:var(--color-border-light)] pt-2">
              {showProcessed ? (
                <>
                  <dt>
                    {usage.tokenAccountingVersion === 1
                      ? t("chat:estimatedTotalProcessed")
                      : t("chat:totalProcessed")}
                  </dt>
                  <dd className="text-right tabular-nums text-foreground">
                    {formatContextWindowTokens(usage.totalProcessedTokens ?? null)}
                  </dd>
                </>
              ) : null}
              {hasCost ? (
                <>
                  <dt>{t("chat:sessionCostLabel")}</dt>
                  <dd className="text-right tabular-nums text-foreground">
                    {formatCostUsd(cumulativeCostUsd)}
                  </dd>
                </>
              ) : null}
            </dl>
          ) : null}

          {usage.claudeCache || props.showClaudeCache ? (
            <ClaudeCacheDetails observation={usage.claudeCache ?? undefined} nowMs={nowMs} />
          ) : null}

          {props.compactAction ? (
            <div className="flex items-center gap-2.5 border-t border-[color:var(--color-border-light)] pt-2">
              <Button
                type="button"
                variant="outline"
                size="xs"
                className="shrink-0"
                disabled={
                  props.compactAction.disabledReason !== null || props.compactAction.isSubmitting
                }
                onClick={() => {
                  void props.compactAction?.onCompact();
                }}
              >
                {props.compactAction.isSubmitting
                  ? t("chat:startingCompaction")
                  : t("chat:compactNow")}
              </Button>
              <p className="min-w-0 leading-snug">
                {props.compactAction.disabledReason ??
                  t("chat:compactionProcessesThisConversationAndConsumesUsageLaterTurns")}
              </p>
            </div>
          ) : null}
        </div>
      </PopoverPopup>
    </Popover>
  );
}

/** Thin used-vs-limit bar; turns amber near the limit and red when nearly full. */
function UsageBar({ percentage }: { percentage: number }) {
  const tone =
    percentage >= 90 ? "bg-destructive" : percentage >= 70 ? "bg-warning" : "bg-foreground/80";
  return (
    <div className="h-1.5 overflow-hidden rounded-full bg-[var(--color-text-foreground-tertiary)]/30">
      {/* scaleX instead of width so value changes animate on the compositor. */}
      <div
        className={`h-full w-full origin-left rounded-full ${tone} transition-transform duration-300 ease-[cubic-bezier(0.23,1,0.32,1)] motion-reduce:transition-none`}
        style={{ transform: `scaleX(${percentage / 100})` }}
      />
    </div>
  );
}
