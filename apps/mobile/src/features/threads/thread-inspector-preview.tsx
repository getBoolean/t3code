import {
  NavigationContainer,
  NavigationIndependentTree,
  useIsFocused,
  useNavigation,
  type NavigationState,
  type StaticScreenProps,
} from "@react-navigation/native";
import { EnvironmentId, ThreadId } from "@t3tools/contracts";
import { use, useState, type ReactNode } from "react";
import { Modal, Platform, View } from "react-native";
import { useSafeAreaInsets } from "react-native-safe-area-context";

import { LocalPreviewScreen } from "../browser/LocalPreviewRouteScreen";
import { DevicePreviewScreen } from "../devices/DevicePreviewRouteScreen";
import { AttachmentFileScreen } from "../files/AttachmentFileScreen";
import {
  FilePreviewCloseContext,
  FilePreviewExpandContext,
} from "../files/file-preview-presentation";
import { ThreadFileScreen, ThreadFilesTreeScreen } from "../files/ThreadFilesRouteScreen";
import { useMobileNavigationTheme } from "../../lib/useMobileNavigationTheme";
import { createV5StackNavigator } from "../../native/createV5StackNavigator";
import { WorkspaceSlotOptionsContext } from "../../native/v5-workspace-context";
import {
  AdaptiveWorkspaceContext,
  WorkspacePaneStateContext,
} from "../layout/adaptive-workspace-context";
import { InspectorCloseContext } from "../layout/inspector-bar-store";
import { pageRoute } from "../layout/route-options";
import {
  WorkspaceContentWidthContext,
  WorkspaceSettledContentWidthContext,
} from "../layout/workspace-content-width";
import {
  ThreadInspectorNavigationContext,
  type ThreadInspectorTarget,
} from "./thread-inspector-navigation";
import { linkedThreadRouteParams } from "./linkedThreadRoute";
import { LinkedThreadView } from "./LinkedThreadSheet";
import type { ThreadInspectorPresentation } from "./thread-inspector-header";

const PreviewStack = createV5StackNavigator<
  {
    Thread: { readonly environmentId: string; readonly threadId: string };
  } & Pick<ReactNavigation.RootParamList, "ThreadAttachment" | "ThreadFile" | "ThreadFiles">
>();

function InspectorFileScope({ children }: { readonly children: ReactNode }) {
  const workspace = use(AdaptiveWorkspaceContext);
  const paneState = use(WorkspacePaneStateContext);
  return (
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
  );
}

/** A thread shown beside or over the workspace does not take the workspace's content width. */
export function InspectorContentScope({ children }: { readonly children: ReactNode }) {
  return (
    <WorkspaceContentWidthContext value={null}>
      <WorkspaceSettledContentWidthContext value={null}>
        {children}
      </WorkspaceSettledContentWidthContext>
    </WorkspaceContentWidthContext>
  );
}

export function ThreadInspectorPreview(props: {
  readonly target: ThreadInspectorTarget;
  readonly onBack?: () => void;
  readonly onClose: () => void;
  readonly onOpen: (target: ThreadInspectorTarget) => void;
  readonly renderThread: (
    props: StaticScreenProps<{ readonly environmentId: string; readonly threadId: string }> & {
      readonly inspectorPresentation: ThreadInspectorPresentation;
    },
  ) => ReactNode;
}) {
  const navigation = useNavigation();
  const focused = useIsFocused();
  const theme = useMobileNavigationTheme();
  const insets = useSafeAreaInsets();
  const closeInspector = use(InspectorCloseContext);
  const { target } = props;
  const targetKey = `${target.environmentId}:${target.threadId}`;
  const [expandedTarget, setExpandedTarget] = useState<string | null>(null);
  const expanded = expandedTarget === targetKey;
  const [previewState, setPreviewState] = useState<{
    readonly targetKey: string;
    readonly state: NavigationState;
  } | null>(null);
  const localState = previewState?.targetKey === targetKey ? previewState.state : undefined;
  const maximizeDevice = (deviceKey: string | null) => {
    props.onOpen({ ...target, deviceKey: deviceKey ?? undefined });
    navigation.navigate("ThreadDevicePreview", {
      environmentId: target.environmentId,
      threadId: target.threadId,
      deviceKey: deviceKey ?? undefined,
    });
  };
  if (!focused) return null;
  const presentFiles = (content: ReactNode) =>
    expanded ? (
      <Modal presentationStyle="fullScreen" visible onRequestClose={() => setExpandedTarget(null)}>
        <View
          className="flex-1 bg-screen"
          style={{ paddingTop: insets.top, paddingBottom: insets.bottom }}
        >
          {content}
        </View>
      </Modal>
    ) : (
      content
    );
  return (
    <ThreadInspectorNavigationContext value={props.onOpen}>
      <InspectorContentScope>
        {target.type === "localPreview" && target.url ? (
          <LocalPreviewScreen
            key={`${target.environmentId}:${target.url}`}
            environmentId={EnvironmentId.make(target.environmentId)}
            url={target.url}
            onClose={props.onClose}
            onMaximize={(url) => {
              props.onOpen({ ...target, url });
              navigation.navigate("ThreadLocalPreview", {
                environmentId: target.environmentId,
                url,
              });
            }}
          />
        ) : target.type === "linkedThread" && target.linked ? (
          <LinkedThread
            key={`${target.linked.viaEnvironmentId}:${target.environmentId}:${target.threadId}`}
            thread={target}
            linked={target.linked}
            onBack={props.onBack}
          />
        ) : target.type === "device" ? (
          <DevicePreviewScreen
            key={`${target.environmentId}:${target.threadId}`}
            environmentId={EnvironmentId.make(target.environmentId)}
            threadId={ThreadId.make(target.threadId)}
            initialDeviceKey={target.deviceKey}
            onClose={props.onClose}
            onMaximize={maximizeDevice}
          />
        ) : (
          presentFiles(
            <View className="flex-1 bg-screen">
              <FilePreviewExpandContext
                value={expanded ? null : () => setExpandedTarget(targetKey)}
              >
                <FilePreviewCloseContext value={expanded ? () => setExpandedTarget(null) : null}>
                  <WorkspaceSlotOptionsContext value={null}>
                    <InspectorCloseContext value={expanded ? null : closeInspector}>
                      <NavigationIndependentTree>
                        <NavigationContainer
                          key={targetKey}
                          theme={theme}
                          initialState={localState}
                          onStateChange={(state) => {
                            if (state) setPreviewState({ targetKey, state });
                          }}
                          onUnhandledAction={navigation.dispatch}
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
                                  inspectorPresentation: expanded
                                    ? { onClose: () => setExpandedTarget(null) }
                                    : {
                                        ...(props.onBack ? { onBack: props.onBack } : {}),
                                        onMaximize: () =>
                                          navigation.navigate("ThreadInspectorFullscreen", {
                                            environmentId: screen.route.params.environmentId,
                                            threadId: screen.route.params.threadId,
                                          }),
                                      },
                                })
                              }
                            </PreviewStack.Screen>
                            <PreviewStack.Screen name="ThreadAttachment">
                              {(screen) => (
                                <InspectorFileScope>
                                  <AttachmentFileScreen {...screen} />
                                </InspectorFileScope>
                              )}
                            </PreviewStack.Screen>
                            <PreviewStack.Screen name="ThreadFile">
                              {(screen) => (
                                <InspectorFileScope>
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
                    </InspectorCloseContext>
                  </WorkspaceSlotOptionsContext>
                </FilePreviewCloseContext>
              </FilePreviewExpandContext>
            </View>,
          )
        )}
      </InspectorContentScope>
    </ThreadInspectorNavigationContext>
  );
}

/** A linked environment's read-only thread in the inspector; Maximize gives it the whole screen. */
function LinkedThread(props: {
  readonly thread: Pick<ThreadInspectorTarget, "environmentId" | "threadId">;
  readonly linked: NonNullable<ThreadInspectorTarget["linked"]>;
  readonly onBack?: () => void;
}) {
  const navigation = useNavigation();
  const params = linkedThreadRouteParams(
    {
      environmentId: EnvironmentId.make(props.thread.environmentId),
      threadId: ThreadId.make(props.thread.threadId),
    },
    {
      viaEnvironmentId: EnvironmentId.make(props.linked.viaEnvironmentId),
      label: props.linked.label,
    },
    props.linked.title ?? null,
  );
  return (
    <LinkedThreadView
      target={{
        viaEnvironmentId: EnvironmentId.make(params.viaEnvironmentId),
        environmentId: EnvironmentId.make(params.environmentId),
        threadId: ThreadId.make(params.threadId),
        label: params.label,
        title: params.title ?? null,
      }}
      presentation={{
        ...(props.onBack ? { onBack: props.onBack } : {}),
        onMaximize: () => navigation.navigate("LinkedThreadFullscreen", params),
      }}
    />
  );
}
