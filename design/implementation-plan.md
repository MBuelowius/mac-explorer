# Mac-native Explorer implementation plan

Open [the UI reference board](ui-reference-board.html) first. The revised direction makes the wide address bar and explicit command controls the central feature of the top chrome. It includes the native AppKit control study and official screenshots.

Direction confirmed on 6 October 2026: retain Windows Explorer's navigation and file workflows, adapted to macOS controls. This document preserves the historical design plan and is not the current implementation specification. The Explorer Study prototype is retained at `build/reference/Explorer Study.app`; its source remains in `design/native-prototype.swift`. It is a native AppKit control prototype with sample files. Its command buttons do not perform file operations.

## Product and platform

Build a standalone Swift file manager for macOS 26 and later. Compile with the current stable Xcode SDK, check API availability against the deployment target, and verify the app on macOS 26 and 27. Liquid Glass arrived with the macOS 26 design; Apple's current design-resource page provides a macOS 27 UI kit. [Apple design resources](https://developer.apple.com/design/resources/), [Liquid Glass adoption](https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass).

The useful difference from Finder is an Explorer-style expandable navigation tree, a prominent address bar, explicit file commands, a visible parent-folder command, a default Details view, and clear file-operation progress. Keep Mac conventions for selection, menus, shortcuts, Quick Look, drag and drop, and window management.

Treat this as a new implementation of the workflow. Use public macOS APIs and original branding. It opens alongside Finder; becoming a system-wide replacement for Finder is outside the first release.

## UI references and what to adopt

| Reference | Use in this app | Adaptation |
|---|---|---|
| [Windows 11 File Explorer](https://support.microsoft.com/en-us/windows/experience/fileexplorer/file-explorer-in-windows) | Tabs, Home, pinned folders, expandable locations, address path, common file commands | Map drives to macOS volumes and favorites; use native menus and Command shortcuts. The official screenshot is in `references/windows-explorer.png`. |
| [Current Finder](https://support.apple.com/guide/mac-help/organize-your-files-in-the-finder-mchle9f0a1b2/27/mac/27) | Toolbar grouping, sidebar hierarchy, native file icons, compact browsing | Keep Explorer's expandable folder tree and parent-folder navigation. Screenshot: `references/finder.png`. |
| [Finder Preview pane](https://support.apple.com/guide/mac-help/organize-your-files-in-the-finder-mchle9f0a1b2/27/mac/27) | Selection-driven preview and metadata at the right edge | Start with one optional inspector; multiple selection shows an aggregate summary. Screenshot: `references/finder-preview.png`. |
| [Apple materials guidance](https://developer.apple.com/design/human-interface-guidelines/materials) and [AppKit adoption reference](https://developer.apple.com/videos/play/wwdc2025/310/) | System-rendered navigation surfaces and controls | Standard toolbar and split-view roles supply the material. Keep the file content readable and avoid custom blur layers. Relevant transcript sections: App structure and Controls. |
| [Apple macOS UI kit](https://developer.apple.com/design/resources/) | Window anatomy, control metrics, appearances, spacing | Use the current macOS kit for design review, then validate the real controls in a native prototype. |

These are visual and behavior references. Inclusion of an official screenshot is not evidence that an implementation already matches it. The screenshots retain their source owners' branding and belong to the research board, not the app's bundled assets.

## Window layout

Start at approximately 1200 × 760 points. Validate an initial minimum around 900 × 600 points. These are design targets; let native controls choose intrinsic heights and revise minimums after the prototype.

1. **Window and tabs:** native titlebar, traffic lights, and AppKit window tabs. Each tab owns its folder, history, selection, scroll position, sort, view, and search state. Avoid a redundant folder title consuming the address bar's width. Test native tab dragging, overflow, new-window detachment, and restoration in the first prototype.
2. **Navigation and command chrome:** make the omnibar/address bar the dominant control. Back, Forward, Up, and Refresh sit directly beside it; folder-scoped search sits at the trailing edge. Below, show New, Cut, Copy, Paste, Rename, Share, Trash, Sort, View, and More as explicit native icon controls and menu buttons. Keep the two rows distinct: location above, file operations below. Toolbar groups get system material; buttons use native shapes and metrics. Do not hide the everyday file commands behind a generic Actions button.
3. **Sidebar:** Home, Favorites, and Locations. Use disclosure controls to expand authorized folders on demand. Show mounted volumes by their real names. Sidebar width starts near 220 points, is resizable, and can collapse. Packages appear as items by default; Show Package Contents is explicit.
4. **Content and preview:** default sortable Details table with Name, Date Modified, Kind, and Size; optional icon grid. Folders-first sorting is configurable. An optional 280-point inspector shows a preview, size, kind, dates, and location. When space is tight, collapse the inspector before removing file columns.
5. **Status and activity:** bottom text reports item count and selection size. A labeled activity control opens file-operation details with progress, source, destination, completed items, failures, and cancellation. Passive counts are text, not glass-backed buttons.

### Omnibar interaction contract

The address bar is a first-release feature, not a secondary path label. At the initial window width, allocate about 45–55% of the navigation row to it; allow expansion when search contracts. Back/Forward/Up/Refresh keep fixed intrinsic sizes. A separate scoped search control preserves Explorer's visible distinction between going to a location and finding files.

| State | Behavior |
|---|---|
| Browsing | Native path components show the volume and ancestors. Clicking a component opens that folder; its context menu exposes child folders, Copy Path, and Open in New Tab. Preserve the current component when earlier ancestors must collapse. |
| Address editing | Command-L or a deliberate address click selects the complete POSIX path in a native text field. Accept `/…`, `~/…`, and a local `file://` URL. Offer recent locations and asynchronous folder completions in a native suggestion popup. Return navigates; Escape restores the prior path without navigation. |
| Folder search | Command-F focuses the search field beside the address bar. Show an explicit current-folder scope and an include-subfolders option; preserve the location path while results are visible. Search terms never silently become a navigation target. |
| Invalid or inaccessible address | Keep the typed path so the user can correct it. Explain the specific missing, denied, or disconnected location. Retain the previous folder and Back history until navigation succeeds. |
| Narrow window | Protect the address bar's useful width first. Search can contract to its native search control; secondary command labels collapse to named icons or overflow. The navigation buttons and current folder remain visible. |

The native control study demonstrates breadcrumb display, Command-L editing, a suggestion dropdown, and sample-file filtering through the separate search field. It does not yet perform filesystem completion, navigation, or writes. The shipping omnibar must use the current tab's state and must not assume one fixed address width.

## Native control choices

Use an AppKit window shell and browsing controls. SwiftUI is suitable for settings and simple inspector or sheet content hosted through `NSHostingView`. This is a proposed architecture chosen for tree navigation, dense tables, drag and drop, and responder-chain behavior.

| Surface | Native implementation | Behavior to validate |
|---|---|---|
| Window, tabs, toolbar | `NSWindow`, `NSWindowController`, `NSToolbar`, `NSToolbarItemGroup` | Native tab groups, toolbar customization and overflow, action validation |
| Pane structure and folder tree | `NSSplitViewController`, sidebar/inspector split-item roles, `NSOutlineView` | Automatic material, resize/collapse, lazy expansion, keyboard focus |
| Omnibar and scoped search | Wide custom `NSToolbarItem` containing `NSPathControl` and a native address editor/suggestion popup; separate `NSSearchToolbarItem` | Breadcrumbs, Command-L, folder completions, explicit scope, invalid addresses, flexible width |
| Files | `NSTableView`, `NSCollectionView`, `NSScrollView` | Multi-selection, sorting, column resize, rename, drag and drop |
| Preview and commands | `QLPreviewPanel`, `QLPreviewView`, `QLThumbnailGenerator`, `NSMenu`, `NSAlert`, `NSSharingServicePicker` | Quick Look, optional preview, cached thumbnails, collision sheets, share services |

API references: [NSOutlineView](https://developer.apple.com/documentation/appkit/nsoutlineview), [NSPathControl](https://developer.apple.com/documentation/appkit/nspathcontrol), [NSTableView](https://developer.apple.com/documentation/appkit/nstableview), [native window tabs](https://developer.apple.com/documentation/appkit/nswindow/tabbingmode), [Quick Look panel](https://developer.apple.com/documentation/quicklookui/qlpreviewpanel).

### Liquid Glass and visual rules

Let macOS supply the standard toolbar, sidebar, inspector, menus, and control treatment. Choose the correct structural roles before adding custom effects. Avoid a legacy visual-effect background that covers a split item's automatic material. Use a custom `NSGlassEffectView` only if a necessary control cannot use the standard chrome. [AppKit adoption reference](https://developer.apple.com/videos/play/wwdc2025/310/).

Use system fonts, semantic label/background colors, the user's accent color, actual file icons, and SF Symbols with accessible action names. Command controls should look like a desktop file manager: compact native icon buttons, clear groups, and labeled New/Sort/View menus. Avoid outlined web-button boxes around every command. Keep content surfaces flat. Size controls through intrinsic metrics and Auto Layout; provide default and compact file-row density. Custom drop markers and separators are straight rectangles. The app has no decorative gradients, glow, promotional badges, or extra shadow layers.

Test Light and Dark appearances, Reduce Transparency, Increase Contrast, Reduce Motion, inactive windows, Full Keyboard Access, and VoiceOver. The reference board should show native screenshots for control shape and material. Those screenshots are appearance evidence for the tested OS, not proof of filesystem or release behavior.

## First-release scope

| Area | Required for first release | Later work |
|---|---|---|
| Browse and navigate | Tabs, folder tree, favorites, volumes, history, Up/Refresh, wide omnibar with path editing and folder suggestions, Details and Icons, hidden-item toggle, saved view preferences | Split panes, Column and Gallery modes |
| Work with files | Open/Open With, create folder, rename, copy, move, duplicate, trash, drag and drop, visible operation progress, collision handling, safe supported undo | Batch rename, archive tools, automation, resumable transfers |
| Find and inspect | Explicit folder-scoped filename search with kind/date filters; Quick Look; metadata inspector | Whole-Mac indexed search, file-content search, saved searches |
| Home and settings | Plain list of pinned folders and files opened through this app; startup-folder choice, density, extensions, folders-first, reopen tabs | Imported system recent-file history, photo library, advanced tag editor |
| Local and mounted storage | Accessible local folders, external disks, and already-mounted network/cloud-provider locations | Remote connection client, cloud account login, custom sync-status UI, shell extensions |

Cloud-provider folders follow the installed provider's filesystem behavior. Do not promise full Finder integration or provider-specific status parity. Avoid downloading file contents just to enumerate a folder; verify thumbnail behavior for placeholders and provide an explicit preview/open action when a download is needed.

## Essential interaction states

| State | User sees | Next valid action |
|---|---|---|
| First launch or no saved location | Home with available favorites and Open Folder | Open a folder; request access when the OS requires it |
| Empty folder / loading / no search results | Separate, plain messages; loading shows real partial results and progress | Create a folder, wait/cancel loading, or clear/change search |
| Access denied / disconnected location | Folder and reason, without an empty-folder claim | Choose a permitted folder, grant applicable access, or reconnect the volume |
| Name collision | Native sheet with both item details, Keep Both, Skip, and Replace; batch choice is explicit | Choose a resolution; replacement is never preselected |
| Transfer failure or cancellation | Completed and failed items remain visible; source and destination are named | Retry failed items only when their outcome is known, or inspect the destination |

Keyboard defaults: Command-T new tab; Command-W close tab; Command-[ / ] back/forward; Command-Up parent; Command-L edit path; Command-F folder search; Shift-Command-N new folder; Return rename; Command-Down open; Space Quick Look; Command-C/V copy/paste; Option-Command-V move copied items; Command-Delete move to Trash; Command-Z undo supported actions. Arrow-key selection and disclosure follow native controls. Menu entries show shortcuts and action availability.

Dragging within a volume should default to move; across volumes should default to copy, with standard modifier behavior and a visible operation cursor. Verify filesystem and destination capabilities before enabling a command. A mixed or read-only selection explains which items cannot be changed.

## Filesystem design and access

Separate navigation state, directory reads, thumbnails, and mutations. A directory-reading actor emits incremental snapshots; cancel stale work when a tab navigates away. View controllers apply snapshots on the main actor. Use stable filesystem identity where available, with an explicit fallback for filesystems that lack it; paths alone are insufficient after renames.

An app-wide file-operation actor owns copy/move/rename/trash work, destination conflicts, cancellation, and outcome records. Keep filesystem I/O off the main thread. Use Foundation file APIs, coordinated access where required, `NSWorkspace` for opening items and apps, and macOS trash APIs for deletion. Do not wrap every filesystem call indiscriminately in coordination; validate per-operation behavior. [FileManager](https://developer.apple.com/documentation/foundation/filemanager), [NSFileCoordinator](https://developer.apple.com/documentation/foundation/nsfilecoordinator).

Preserve permissions, extended attributes, resource forks, symlinks, and package boundaries as required by the operation. Never follow directory symlinks recursively without cycle protection. Cross-volume moves must verify the destination before deleting the source. Cancellation must not remove completed destination files or lose originals. Keep partial-output cleanup scoped to files created by the current job. Progress is indeterminate when byte totals are unknown.

Use `UndoManager` only for actions whose inverse can be safely verified. If source or destination changed externally, stop the undo and explain the conflict. Persist operation records so an interrupted job can be reported on restart; automatic resume is a later feature. Watch visible locations and refresh affected rows after external changes without losing selection. Thumbnails use bounded caching and prioritize visible items.

Recommended initial distribution: Developer ID signed and notarized download, with Hardened Runtime. This supports a general-purpose file manager while still respecting macOS privacy controls. Do not ask for Full Disk Access during onboarding. If App Store distribution is selected, plan for App Sandbox, user-selected folder access, security-scoped bookmarks, and a narrower access model before building the filesystem layer. [App Sandbox](https://developer.apple.com/documentation/security/app-sandbox), [notarization](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

## Build sequence and estimates

Estimate for one experienced macOS engineer using AI assistance, with human review and QA: **25–40 working days**, roughly **5–8 weeks**. Estimates start after project setup and exclude store review or additional remote-storage clients. Revise after phase 1 measures the native tab and permission behavior.

| Order | Bounded deliverable | Estimate | Completion gate |
|---|---|---|---|
| 1 | Native window prototype: tabs, navigation row, wide omnibar, explicit command row, tree, table, optional inspector using sample files | 2–3 days | Address editing and completions, actual Liquid Glass, keyboard focus, narrow-width behavior, Light/Dark, and Reduce Transparency checked on target OS versions |
| 2 | Read-only navigation: live directory reads, favorites, volumes, history, saved tab/view state | 4–6 days | No writes; navigation works with large folders, packages, symlinks, denied access, and a disconnected drive |
| 3 | File operations: create, rename, copy, move, trash, drag and drop, collisions, cancellation, supported undo | 8–12 days | Fixture-based integrity tests cover interruption, replacement, partial failure, and cross-volume moves; native UI displays actual outcomes |
| 4 | Icons, thumbnail cache, folder search, Quick Look, inspector, Home, settings | 5–8 days | Searches keep their scope, rapid navigation cancels stale work, previews do not block the UI, and provider-placeholder behavior is documented |
| 5 | Accessibility, performance, OS compatibility, signing, notarization, and clean-Mac validation | 6–11 days | Keyboard and VoiceOver review passes; released build installs and launches on a clean Mac; signing and delivery are verified separately |

## Acceptance targets

1. **Integrity:** test name collisions, same-volume and cross-volume moves, case-only renames, Unicode names, file packages, symlinks, permissions, external changes, full disks, disconnects, and cancellation in disposable folders. Verify content and relevant metadata; no silent replacement or data loss.
2. **Responsiveness:** on a recorded reference Apple Silicon Mac and local SSD, target first visible rows within 300 ms for 1,000 items, and within 1 second for 10,000 items, with incremental results. Target cached tab switches under 100 ms. These are goals to measure, not demonstrated results or network-storage guarantees.
3. **Native behavior:** verify tab/window restoration, file clipboard and drag-and-drop exchange with Finder, Open With, Quick Look, menus, keyboard selection, resize, inactive-window selection, and permission recovery in the actual app.
4. **Accessibility:** complete browsing, rename, transfer, and collision resolution with keyboard alone and with VoiceOver. Check non-color status cues and all system appearance/accessibility settings named above.
5. **Distribution:** test signed and notarized builds on macOS 26 and 27, Apple Silicon first; add Intel packaging only if it is part of the chosen hardware support. Unit tests, unsigned builds, visual checks, signing, notarization, and clean-machine delivery are separate evidence gates.

## First implementation action

Complete the native AppKit control prototype's omnibar behavior: fluid width, valid/invalid path handling, asynchronous folder completions, Escape cancellation, and per-tab focus. Review the native top chrome and command groups before implementing file writes.
