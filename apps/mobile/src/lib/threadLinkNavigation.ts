import type { EnvironmentId, OrchestrationV2Subagent, ScopedThreadRef } from "@t3tools/contracts";
import {
  guessThreadLinkRef,
  threadLinkCandidates,
  type ThreadLink,
} from "@t3tools/shared/threadLinks";

export function resolveThreadLinkRef(
  link: ThreadLink,
  environmentId: EnvironmentId,
  hasThread: (ref: ScopedThreadRef) => boolean,
  refs: () => ReadonlyArray<ScopedThreadRef>,
  subagents: ReadonlyArray<Pick<OrchestrationV2Subagent, "childThreadId">> = [],
): ScopedThreadRef | null {
  const known = threadLinkCandidates(link, environmentId).find(hasThread);
  if (known) return known;
  if (
    link.environmentId === environmentId &&
    subagents.some((subagent) => subagent.childThreadId === link.threadId)
  )
    return { environmentId, threadId: link.threadId };
  return link.environmentId === null
    ? guessThreadLinkRef(link, refs())
    : { environmentId: link.environmentId, threadId: link.threadId };
}
