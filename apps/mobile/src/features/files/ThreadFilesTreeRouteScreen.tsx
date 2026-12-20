import { ThreadRouteScreen } from "../threads/ThreadRouteScreen";
import { ThreadFilesTreeScreen, type ThreadFilesRouteScreenProps } from "./ThreadFilesRouteScreen";

export function ThreadFilesTreeRouteScreen(props: ThreadFilesRouteScreenProps) {
  return (
    <ThreadFilesTreeScreen
      {...props}
      renderThread={(screen) => <ThreadRouteScreen {...screen} />}
    />
  );
}
