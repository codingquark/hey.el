# Changelog

## Unreleased

- Keep temporary attachment files until the download process stops, even
  when setup fails and Emacs cannot stop the process immediately.
- Avoid counting lines during row navigation and when the selected posting
  survives a refresh.
- Reject working directories inside Git or HEY projects before creating
  missing directories.

## 0.4.0 - 2026-11-19

- Start tracking window size and time zone changes when a HEY list opens.
- Reuse a pending thread read when reopening the same posting. Let Emacs
  style the visible Markdown on redisplay so short threads open faster.
- Show at least ten entries when opening or refreshing The Feed, when
  available. Display each page as it arrives and keep point on the current row.
- Keep rendered messages in place when a thread refresh returns the same
  content, including after a failed read or a change in list context.
  Append new replies or replace the final message without rebuilding the
  earlier entries.
- Index postings as pages arrive. Return directly to the original row when
  the list's point is still on it. Skip hidden columns and header times in
  narrow lists.
- Find links within the current message when moving through long threads.
  Skip Markdown's full link lookup when point is on ordinary prose.
  Reference links still use definitions from the accessible thread.
- Reuse the thread's message count when redrawing its header and share local
  date information when formatting rows with different timestamps.
- Append new list rows without rebuilding existing rows, and update request
  status separately. Reuse formatted dates until the source, local date,
  timezone, or locale changes; explicit refresh clears the date cache.
- Keep loaded threads visible during refresh, preserve message-relative reading
  positions, and show cached contents with recovery guidance after failures.
- Fontify thread bodies as they become visible and preserve metadata faces
  during later fontification.
- Cache list header counts until rows change and navigate directly between
  message boundaries. Index attachment message context once per render.
- Reduce repeated metadata, membership, and date formatting work. Deduplicate
  attachments and thread senders with hash tables while preserving their order.
- Remove Unicode C1 controls from metadata as well as raw control bytes.
- Add `make benchmark` for repeatable, synthetic performance measurements.
- Mark one thread read with `r` in list and thread buffers. Keep opening a
  thread free of mailbox changes. Retain posting identity, update matching
  rows after acknowledgment, and check read state without moving point.
- Admit only the explicit mark-read operation through the mailbox mutation
  boundary. Exercise it with synthetic mail in tests and the demo.
- Clear mark-read progress from the header when the write finishes. Keep
  successful requests quiet and report errors in the echo area without logging.
- Redraw only rows whose read state changes. Check loaded pages until all
  pending targets have a read state, preserving point and pagination.
- Show CLI recovery hints for failed mail reads and attachment operations.
  Keep download hints out of the message log.
- Open http and https body links with `RET` through `browse-url`; show their
  destinations with `l` and copy them with `c`. Root-relative links resolve
  to the official HEY origin; non-web schemes stay inert. The `b` and `y`
  targets remain limited to the official application.
- Preserve percent-encoded destinations and handle multiline link titles.
- Restore ampersands escaped by the CLI in body link destinations.
- Show the address used to send a message when the CLI supplies it. Label
  internal notes and share notices and exclude them from message counts and
  the thread's sender list.
- Preserve sign-in recovery guidance when the CLI cannot clear its HTTP
  cache after a refused refresh token.
- Explain how to recover when the HEY CLI cannot set an attachment's macOS
  quarantine attribute.
- Echo link destinations on entry without logging them to `*Messages*`.
  Truncate long previews with an ellipsis; copy and open complete destinations.
  Suppress competing Markdown Eldoc output only in HEY thread buffers.

## 0.3.0 - 2026-09-12

- List thread attachments with `A`, including embedded files and partial-read
  notices. Save to a new local file with `s` or `RET`; cancel with `c`.
  Returning to the thread keeps downloads running. Never replace destinations.
- Require HEY CLI 1.4.3 for attachment discovery and download fixes. Local
  saving requires a filesystem supporting hard links.
- Verify the downloaded attachment's identity, path, file type, and size
  before creating the destination. Clean up temporary downloads after the
  process stops, including on failure, cancellation, timeout, or buffer death.
- Preserve the return path from attachments through the thread to the mail
  list, including repeated visits and other-window displays on Emacs 28.2
  and newer.
- Show saving in the header only while a download runs. Report start and final
  results in the echo area.
- Ignore callbacks delivered during cancellation of a superseded request.
- Deduplicate first-page rows as well as appended results.
- Restrict thread metadata styling to the preamble.
- Consolidate documentation and shorten comments and docstrings.

## 0.2.0 - 2026-09-08

- Show unread/displayed header counts at every width. Use `?` for unknown read
  state and `0/0` for an empty list.
- Give each header element a separate `hey-header-*` face with `header-line`
  as a fallback. Prioritize failure over warning and ordinary state.
- Lead headers with account or source; omit the package name.
- Leave aggregate bundle timestamps blank. Open bundles through their
  contact's seen-and-unseen thread list when a contact ID is available.
- Order columns as Subject, Sender, Labels / collections, and When. Remove
  Summary. Cap flexible Subject and Sender widths at configurable 70 and 24
  columns. Keep When subdued and right-aligned in 12 columns.
- Leave spare width after the table and a two-column gutter while column
  minimums fit. The minimal table stops shrinking at 16 columns.
- Clip memberships to their column and retain full values in help text.
- Offer `[Load more]` below lists with another page. Accept `RET`, mouse-2,
  or `M`; hide the button during requests and after exhaustion. Anchor appends
  on the last loaded row.
- Leave search read state unknown because the CLI supplies no authoritative
  `seen` field. Retain the true-only seen rule for other sources.
- Distinguish missing-CLI and configured-path failures with actionable guidance
  that omits paths and operating-system errors.

## 0.1.0 - 2026-09-03

- Establish the three-library model, transport, and read-only UI architecture.
- Add synthetic fixtures, a fake CLI, isolated checks, deterministic packaging,
  and clean-install verification. Test Emacs 28.2 and 30.2 in CI.
- Reuse bundle buffers and make demo bundles expand to readable threads.
- Publish repository metadata and the MIT License.
- Support strict Checkdoc checks across the Emacs matrix and update the pinned
  checkout action for Node 24.
- Add theme-inheriting faces and optional current-row highlighting through
  `hey-highlight-current-row`.
- Treat a posting as seen only when the CLI returns literal JSON `true`.
- Show list dates as today, yesterday, or an ISO date, with safe fallbacks.
- Split flexible wide-layout space three-to-two between Subject and Summary;
  retain truncated values in help and omit all-empty memberships.
- Generate `hey-pkg.el` from package headers instead of tracking it.
