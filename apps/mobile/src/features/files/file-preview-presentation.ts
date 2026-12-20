import { useGT } from "gt-react-native";
import { createContext, use } from "react";

import type { AppBarAction } from "../../components/ui/AppBar";

export const FilePreviewExpandContext = createContext<(() => void) | null>(null);

export function useFilePreviewExpandActions(): readonly AppBarAction[] {
  const expandPreview = use(FilePreviewExpandContext);
  const gt = useGT();
  if (!expandPreview) return [];
  return [
    {
      accessibilityLabel: gt`Expand`,
      icon: "arrow.up.left.and.arrow.down.right",
      onPress: expandPreview,
    },
  ];
}
