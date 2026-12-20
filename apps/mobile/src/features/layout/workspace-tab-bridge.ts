import { createContext, use, useEffect, useState, type Dispatch } from "react";

import type { WorkspaceTabsAction } from "./workspace/workspace-tabs-state";

function createWorkspaceTabDispatchBridge() {
  let dispatch: Dispatch<WorkspaceTabsAction> | null = null;
  return {
    set: (next: Dispatch<WorkspaceTabsAction> | null) => {
      dispatch = next;
    },
    dispatch: (action: WorkspaceTabsAction) => {
      dispatch?.(action);
    },
  };
}

type WorkspaceTabDispatchBridge = ReturnType<typeof createWorkspaceTabDispatchBridge>;

/** Bridges workspace tab actions from outer layout chrome into the nested WorkspaceTabsProvider. */
export const WorkspaceTabDispatchContext = createContext<WorkspaceTabDispatchBridge | null>(null);

export function useWorkspaceTabDispatchBridge() {
  const [bridge] = useState(createWorkspaceTabDispatchBridge);
  return bridge;
}

export function useRegisterWorkspaceTabDispatch(dispatch: Dispatch<WorkspaceTabsAction> | null) {
  const bridge = use(WorkspaceTabDispatchContext);
  // oxlint-disable-next-line t3code/no-unreasoned-state-sync -- registers the nested workspace tab dispatcher with the outer layout bridge
  useEffect(() => {
    bridge?.set(dispatch);
    return () => {
      bridge?.set(null);
    };
  }, [bridge, dispatch]);
}
