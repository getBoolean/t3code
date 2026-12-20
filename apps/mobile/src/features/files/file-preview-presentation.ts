import { createContext } from "react";

export const FilePreviewExpandContext = createContext<(() => void) | null>(null);

export const FilePreviewCloseContext = createContext<(() => void) | null>(null);
