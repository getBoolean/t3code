import {
  NavigationContainer,
  NavigationIndependentTree,
  StackActions,
  useNavigation,
  type NavigationState,
  type StaticScreenProps,
} from "@react-navigation/native";
import { use, useState, type ReactNode } from "react";
import { Platform, View } from "react-native";

import { AttachmentFileScreen } from "../files/AttachmentFileScreen";
import { FilePreviewExpandContext } from "../files/file-preview-presentation";
import { ThreadFileScreen, ThreadFilesTreeScreen } from "../files/ThreadFilesRouteScreen";
import { useMobileNavigationTheme } from "../../lib/useMobileNavigationTheme";
import { createV5StackNavigator } from "../../native/createV5StackNavigator";
import { WorkspaceSlotOptionsContext } from "../../native/v5-workspace-context";
import {
  AdaptiveWorkspaceContext,
  WorkspacePaneStateContext,
} from "../layout/adaptive-workspace-context";
import { pageRoute } from "../layout/route-options";
import type { ThreadInspectorPresentation } from "./thread-inspector-header";
import type { ThreadInspectorTarget } from "./thread-inspector-navigation";

const PreviewStack = createV5StackNavigator<
  {
    Thread: { readonly environmentId: string; readonly threadId: string };
  } & Pick<ReactNavigation.RootParamList, "ThreadAttachment" | "ThreadFile" | "ThreadFiles">
>();

function InspectorFileScope({
  onExpand,
  children,
}: {
  readonly onExpand?: () => void;
  readonly children: ReactNode;
}) {
  const workspace = use(AdaptiveWorkspaceContext);
  const paneState = use(WorkspacePaneStateContext);
  return (
    <FilePreviewExpandContext value={onExpand ?? null}>
      <AdaptiveWorkspaceContext
        value={{ ...workspace, layout: { ...workspace.layout, usesSplitView: false } }}
      >
        <WorkspacePaneStateContext
          value={{
            ...paneState,
            fileInspector: { supported: false, width: null },
            sidebarToggleable: false,
          }}
        >
          {children}
        </WorkspacePaneStateContext>
      </AdaptiveWorkspaceContext>
    </FilePreviewExpandContext>
  );
}

/**
 * Isolated navigation stack for a subagent inspector preview so opening attachments or workspace
 * files stays inside the inspector pane, while Expand pushes onto the parent root stack.
 */
export function SubagentPreviewNavigator(props: {
  readonly target: ThreadInspectorTarget;
  readonly onBack?: () => void;
  readonly renderThread: (
    props: StaticScreenProps<{ readonly environmentId: string; readonly threadId: string }> & {
      readonly inspectorPresentation: ThreadInspectorPresentation;
    },
  ) => ReactNode;
}) {
  const parentNavigation = useNavigation();
  const theme = useMobileNavigationTheme();
  const { target } = props;
  const targetKey = `${target.environmentId}:${target.threadId}`;
  const [previewState, setPreviewState] = useState<{
    readonly targetKey: string;
    readonly state: NavigationState;
  } | null>(null);
  const localState = previewState?.targetKey === targetKey ? previewState.state : undefined;

  return (
    <View className="flex-1 bg-screen">
      <WorkspaceSlotOptionsContext value={null}>
        <NavigationIndependentTree>
          <NavigationContainer
            key={targetKey}
            theme={theme}
            initialState={localState}
            onStateChange={(state) => {
              if (state) setPreviewState({ targetKey, state });
            }}
            onUnhandledAction={parentNavigation.dispatch}
          >
            <PreviewStack.Navigator
              key={targetKey}
              screenOptions={{
                ...pageRoute(),
                headerBackVisible: true,
                headerShown: Platform.OS !== "android",
              }}
            >
              <PreviewStack.Screen
                name="Thread"
                initialParams={target}
                options={{ headerBackVisible: false }}
              >
                {(screen) =>
                  props.renderThread({
                    route: screen.route,
                    inspectorPresentation: {
                      ...(props.onBack ? { onBack: props.onBack } : {}),
                      onMaximize: () =>
                        parentNavigation.navigate("ThreadInspectorFullscreen", {
                          environmentId: screen.route.params.environmentId,
                          threadId: screen.route.params.threadId,
                        }),
                    },
                  })
                }
              </PreviewStack.Screen>
              <PreviewStack.Screen name="ThreadAttachment">
                {(screen) => (
                  <InspectorFileScope
                    onExpand={() =>
                      parentNavigation.dispatch(
                        StackActions.push("ThreadAttachment", screen.route.params),
                      )
                    }
                  >
                    <AttachmentFileScreen {...screen} />
                  </InspectorFileScope>
                )}
              </PreviewStack.Screen>
              <PreviewStack.Screen name="ThreadFile">
                {(screen) => (
                  <InspectorFileScope
                    onExpand={() =>
                      parentNavigation.dispatch(
                        StackActions.push("ThreadFile", screen.route.params),
                      )
                    }
                  >
                    <ThreadFileScreen {...screen} />
                  </InspectorFileScope>
                )}
              </PreviewStack.Screen>
              <PreviewStack.Screen name="ThreadFiles">
                {(screen) => (
                  <InspectorFileScope>
                    <ThreadFilesTreeScreen {...screen} />
                  </InspectorFileScope>
                )}
              </PreviewStack.Screen>
            </PreviewStack.Navigator>
          </NavigationContainer>
        </NavigationIndependentTree>
      </WorkspaceSlotOptionsContext>
    </View>
  );
}
