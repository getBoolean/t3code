# Fork Changes

High-level record of every change carried in this fork on top of `pingdotgg/t3code`. Each upstream-contributable change lives on its own `contribute/*` branch and is merged into `main`. When upstream lands a fix, drop the corresponding branch and remove its entry here.

## Upstream-Contributable Branches (`contribute/*`)

### `contribute/ios17-support` — iOS / iPadOS 17.0 Support

- **iOS 17.0 minimum target & prebuilt React Native compatibility:** Lowers the iOS deployment target to 17.0 and keeps prebuilt React Native compatible with iOS 17's C++ ABI without compiling React Native from source.
- **Voice input on iOS 17–25:** Adds on-device speech recognition fallback so voice dictation works on iOS versions before iOS 26.
- **Code & diff viewer initial scroll:** Keeps the first lines of code/diff views below the navigation bar on iOS 17.
- **Native scroll list stability:** Prevents crashes when virtualized lists (files, review, archives, pickers) mount on iOS 17.
- **Pre-iOS-26 iPad sidebar, tab dock, and tab state:**
  - Docks the floating tab bar and compose button cleanly inside the sidebar with centered icons, balanced margins, rotation support, and theme-matched chrome aligned with the composer.
  - Fades scrolled content cleanly behind the floating composer and sidebar tab dock on pre-iOS-26 devices so messages and thread rows do not bleed underneath them.
  - Matches the sidebar header tint and drawer surface to the active theme and removes the duplicate Settings button from the sidebar header.
  - Keeps tab selection consistent when switching between Usage, Settings, Chats, and New chat.

### `contribute/subagent-inspector-file-preview` — Subagent Inspector Panel File Navigation

- Opening attachments, files, or file trees inside a subagent inspector preview stays scoped to that subagent pane instead of replacing the parent thread.
- Adds full-screen expand/collapse for files opened inside the subagent inspector without losing local navigation state.
- Resets local preview navigation state when switching between subagents.
- Opens local subagents from the Background Work sheet in the inspector panel instead of replacing the parent thread.

### `contribute/files-inspector-toggle` — Files Inspector Toggle

- Uses the thread header folder button (with filled active state) to both open and close the Files inspector, even if read access changes while the pane is open.
- Removes the redundant close button from the docked Files pane while keeping close available in modal sheets.

### `contribute/file-return-pop-to-thread` — Return to Thread Without Destroying State

- Returning to a thread from a directly opened workspace file pops back to the existing thread route instead of replacing it, preserving scroll position and thread state.

### `contribute/header-menu-action-identity` — Stable Native Header Menu Actions

- Keeps native header toolbar menu actions (such as Preview/Source) bound to the intended action when sibling toolbar buttons appear or disappear.

### `contribute/ipad-pr-screen-reuse` — Reuse iPad Pull Request Screen

- Opening pull request links or badges on iPad reuses the existing pull request screen instead of stacking duplicate screens.

### `contribute/download-only-workspace-files` — Download-Only Binary Workspace Files

- Presents a Save/Share view for binary installers and archives instead of attempting a UTF-8 text read.

### `contribute/markdown-decorative-icons` — Decorative Review Icons in Markdown

- Omits tiny empty-alt decorative HTML icons so they do not render as blank media blocks or break adjacent bold/italic formatting.

### `contribute/subagent-thread-links` — Subagent Thread Links

- Keeps uncached scoped subagent thread links clickable on mobile and web instead of degrading them to unavailable plain text.
- Resolves provider-native `/root/...` subagent links to the corresponding subagent thread.

### `contribute/source-selection-visibility` — Visible Selections in File Preview Source Mode

- Highlights the full selected row (not just a thin left-edge bar) in native Source and Diff views on iOS and Android.
- Applies the active theme's selection accent and prevents top-line selection handle clipping in File Preview's Select text mode.

### `contribute/composer-overlay-inset-guard` — Preserve Thread Feed Bottom Clearance on Initial Layout

- Prevents opening or switching to a thread from shrinking the feed's bottom clearance by a composer row, which hid the latest reply metadata or `Thinking` row behind the `Ask anything` composer.

### `contribute/shared-slot-title-menu-anchor` — Anchor Shared-Slot Header Switcher Menu Under Title

- Keeps the Pull requests / Issues header switcher `MenuView` sized to its label and chevron so the native iOS dropdown anchors beneath the title instead of the far right of the navigation bar.

## Fork-Only Changes (`main`)

- **Hosted relay compatibility for iOS 17:** Reports a compatible iOS major version when registering with upstream's hosted relay until upstream accepts iOS 17 devices.
- **Standalone iOS 17 unsigned IPA CI & releases:** Replaces upstream's CI and release workflows with a single fast iOS 17 unsigned IPA workflow that publishes versioned GitHub prereleases.
- **This change log:** Tracks all carried changes and their `contribute/*` branches at a high level.
