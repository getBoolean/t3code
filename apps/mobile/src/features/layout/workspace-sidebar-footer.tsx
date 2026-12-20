import {
  createContext,
  use,
  useEffect,
  useState,
  useSyncExternalStore,
  type ReactNode,
} from "react";
import { Platform } from "react-native";

import { WorkspaceTabsContext, useWorkspaceTabs } from "./workspace/WorkspaceTabsContext";
import { NATIVE_LIQUID_GLASS_SUPPORTED } from "../../native/native-glass";

function createSidebarFooterSlot() {
  let node: ReactNode = null;
  const listeners = new Set<() => void>();
  return {
    get: () => node,
    set: (next: ReactNode) => {
      if (Object.is(node, next)) return;
      node = next;
      for (const listener of listeners) listener();
    },
    subscribe: (listener: () => void) => {
      listeners.add(listener);
      return () => {
        listeners.delete(listener);
      };
    },
  };
}

type SidebarFooterSlot = ReturnType<typeof createSidebarFooterSlot>;

/** Present only while a pre-iOS-26 iPad JS sidebar column hosts the tab dock. */
export const WorkspaceSidebarFooterContext = createContext<SidebarFooterSlot | null>(null);

export function useSidebarFooterSlot() {
  const [slot] = useState(createSidebarFooterSlot);
  return slot;
}

export function WorkspaceSidebarFooterHost(props: { readonly slot: SidebarFooterSlot }) {
  return useSyncExternalStore(props.slot.subscribe, props.slot.get);
}

/** Bottom list clearance reserved for the docked tab pill inside a pre-iOS-26 iPad sidebar. */
export function preLiquidGlassSidebarFooterClearance(bottomInset: number) {
  return Platform.OS === "ios" && Platform.isPad && !NATIVE_LIQUID_GLASS_SUPPORTED
    ? Math.max(bottomInset, 16) + 84
    : 0;
}

/**
 * Projects `dock` into the JS sidebar column when present (pre-iOS-26 iPad split view),
 * or renders `fallback` inline when the navigator owns the full window width.
 */
export function WorkspaceSidebarFooterPortal(props: {
  readonly visible: boolean;
  readonly dock: ReactNode;
  readonly fallback: ReactNode;
}) {
  const slot = use(WorkspaceSidebarFooterContext);
  const workspace = useWorkspaceTabs();
  const { visible, dock } = props;
  // oxlint-disable-next-line t3code/no-unreasoned-state-sync -- projects the tab dock into the sibling JS sidebar column's footer slot outside this navigator tree
  useEffect(() => {
    slot?.set(
      visible && workspace !== null ? (
        <WorkspaceTabsContext value={workspace}>{dock}</WorkspaceTabsContext>
      ) : null,
    );
  }, [slot, visible, workspace, dock]);
  // oxlint-disable-next-line t3code/no-unreasoned-state-sync -- clears the sidebar footer slot when this navigator unmounts or switches to native columns
  useEffect(
    () => () => {
      slot?.set(null);
    },
    [slot],
  );
  if (slot !== null) return null;
  return visible ? props.fallback : null;
}
