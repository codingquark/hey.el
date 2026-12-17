# hey.el — Read HEY mail in Emacs

`hey.el` is an Emacs interface to [HEY](https://www.hey.com/) through its
[official CLI](https://github.com/basecamp/hey-cli). Browse boxes, bundles,
labels, and collections; search mail; read threads; mark mail read; and save
attachments. Opening a thread leaves its read state unchanged.

- Package name: `hey`
- [Source code and issues](https://github.com/codingquark/hey.el)
- [Change log](CHANGELOG.md)

## Installation

The package requires Emacs 28.2 or newer, `markdown-mode` 2.8 or newer, and
HEY CLI 1.4.3 or newer. Install the CLI and sign in using the
[official instructions](https://help.hey.com/article/1189-using-ai-agents-with-hey).
Authentication belongs to the CLI; there are no tokens to configure in Emacs.
The CLI manages credentials, installation IDs, and its HTTP cache. It can
refresh credentials and update the cache during reads. Recent CLI versions
can also clear both when HEY rejects a refresh token. After an upgrade, the
CLI can refresh HEY agent skills it installed.

On Emacs 29 or newer, evaluate:

```elisp
(package-vc-install "https://github.com/codingquark/hey.el")
```

For Emacs 28.2 or a development checkout, install `markdown-mode` 2.8 or
newer, clone this repository, and add the following to your initialization
file, replacing `/path/to/hey.el` with the checkout's directory:

```elisp
(add-to-list 'load-path "/path/to/hey.el")
(autoload 'hey "hey" nil t)
```

## Getting started

Run `M-x hey` to open the Imbox for the account selected in the CLI. Move to
an entry with `n` or `p`, press `RET` to read it, and press `q` to return.
Use `B` to choose another box or `/` to search mail.

The package defines no global key bindings. After installation, an optional
`use-package` configuration gives the entry command a key:

```elisp
(use-package hey
  :ensure nil
  :commands hey
  :bind ("C-c h" . hey))
```

Set `hey-account` to a linked account ID or `"all"` to choose the starting
account, and `hey-initial-box` to choose the starting box. Changing accounts
with `a` affects only the current list session.

Emacs finds the `hey` executable through `exec-path`. If it cannot find the
CLI, update `exec-path` or set `hey-executable` to its absolute local path.
An invalid explicit path does not fall back to another executable. Startup
errors appear in the list buffer; press `g` to retry after correcting them.

## Reading mail

In the mail list, the following keys are available:

| Key | Command | Action |
| --- | --- | --- |
| `RET` | `hey-open` | Open the entry in this window |
| `o` | `hey-open-other-window` | Open the entry in another window |
| `r` | `hey-mark-read` | Mark the selected thread read |
| `n` / `p` | `hey-next-row` / `hey-previous-row` | Move between entries |
| `g` | `hey-refresh` | Fetch the list again from its first page |
| `M` | `hey-load-more` | Load the next page |
| `B` | `hey-choose-box` | Choose a box |
| `a` | `hey-choose-account` | Choose an account |
| `L` | `hey-choose-label` | Choose a label |
| `C` | `hey-choose-collection` | Choose a collection |
| `/` | `hey-search` | Search the current account |

When more results are available, the list also has a `[Load more]` button.
Activate it with `RET` or mouse-2. Opening a bundle shows its contact's seen
and unseen mail when available.

Opening or refreshing The Feed shows the first page as soon as it arrives.
You can read those rows while Emacs fetches one page at a time until it
shows at least ten entries or runs out of results. Press `M` for the next page.

The header counts unread entries among the displayed results: `3/20` means
three unread out of twenty displayed. Search results have unknown read state
and show `?/20`; an empty list shows `0/0`. Outside search, mail counts as
seen when the CLI reports it as seen or accepts an explicit mark-read request.

If you reopen a thread while its CLI read is still running from the same
list context, Emacs shows the thread buffer and lets that read finish.
Reopening a loaded thread keeps its contents visible while fetching an update.
The update preserves your position within the same message when it still exists.
If the request fails, the header shows `Stale` and the thread keeps its cached
contents with recovery guidance. The cache stays in memory.

In a thread, `n` and `p` move between entries, `SPC` and `DEL` scroll,
`r` marks the thread read, and `A` lists its attachments. Internal notes and
share notices have their own headings. The following keys act on body links:

| Key | Command | Action |
| --- | --- | --- |
| `RET` | `hey-follow-link` | Open the link at point |
| `l` | `hey-show-link` | Show the link destination in the echo area |
| `c` | `hey-copy-link` | Copy the link destination |

The destination also appears when point enters a link. Long echo previews
end with an ellipsis; copying and opening always use the complete destination.
Customize `hey-link-echo-max-width` to change the 80-column preview limit;
narrow windows reduce it further. Root-relative links resolve to
`https://app.hey.com`; non-web schemes stay inert.

Both list and thread buffers provide `b` to open the corresponding HEY URL,
`y` to copy it, `q` to return, and `?` for mode help. These URLs stay limited
to the official HEY application, where you can reply or make other mailbox
changes.

Failed requests show the CLI's recovery hint when available, such as signing
in again or waiting for a rate limit to clear.

## Marking mail read

Press `r` in a list or thread buffer to mark that thread read. The command
acts on the whole thread, keeps point in place, and asks for no confirmation.
Opening or scrolling a thread never marks it read.

Open a bundle before marking one of its threads. Search results support
marking when HEY supplies a posting ID; their displayed read state remains
unknown because search does not report it.

The header shows progress while the request runs and clears it when the write
finishes. Successful requests stay quiet. Errors appear in the echo area
without entering the message log.
After HEY accepts the change, matching list rows and unread counts update.
Open lists that report read state check loaded pages until they find the marked
threads or reach the last loaded page. Rows on unchecked pages stay unchanged.
A failed check does not undo the accepted change. A timeout or interrupted
request may already have reached HEY; refresh before trying again. The package
never retries a mark-read request automatically.

## Saving attachments

Press `A` in a loaded thread to see its attachments, then `s` or `RET` to
save the selected file. Choose a new local destination: saving never replaces
an existing file, directory, or symlink, and does not open the saved file.

In the attachment list, `g` refreshes, `c` cancels a download, and `q` returns
to the thread while the download continues. Killing the attachment buffer
cancels its download. The header shows when saving is active, and the echo
area reports the result.

Saving requires a filesystem that supports hard links. On macOS, HEY CLI
1.8.1 and later also require the filesystem to support the
`com.apple.quarantine` extended attribute. The saved file keeps that
attribute. Downloads use a temporary `.hey-attachment-*` directory beside
the destination, which is removed after completion or cancellation. A crash
may leave this directory behind. The timeout is 120 seconds; customize
`hey-attachment-save-timeout-seconds` to change it.

## Customization

Run `M-x customize-group RET hey RET` to browse the options and faces. Use
`C-h v` to read an option's documentation.

Lists show Subject, Sender, Labels / collections, and When. Narrow windows
omit memberships; the smallest layout keeps Subject and When. Customize
`hey-list-subject-max-width` and `hey-list-sender-max-width` to change the
column widths of 70 and 24. Truncated values remain available in
help text. Dates show today's time or a compact date; bundles without a
single topic leave the date blank.

Faces inherit from the active theme. Customize `hey-unseen-face`,
`hey-date-face`, `hey-label-face`, and `hey-collection-face` for list entries,
`hey-thread-subject-face` for thread headings, and the `hey-header-*` faces
for header elements. Unseen and collection markers convey meaning alongside
color. Set `hey-highlight-current-row` to nil to disable the row highlight.

## Development

Run the full check before submitting a change:

```sh
make check
```

This runs tests, byte compilation, lint, the operation-boundary audit, packaging,
and a clean installation check. Tests use synthetic fixtures and the
repository's fake CLI. A missing fake is an error; tests never fall back to
an installed `hey`. CLI compatibility is checked against its source and
fixtures. Authenticated validation is a separate human check; attachment and
mark-read user testing remain outstanding.

`make bootstrap` installs `markdown-mode` 2.8 and caches the lint tools under
`test/tmp`. We pin `package-lint`, its Emacs compatibility data, and
`melpazoid` by commit and SHA-256 in `tools/common.el`. When updating a pin,
update the matching checksums and start with an empty lint cache.

`make lint` runs Checkdoc, `package-lint`, and the Emacs Lisp declaration,
common, and optional style checks from `melpazoid` on all three libraries.
Diagnostics fail the build. Review the MELPA recipe and its file list
separately when submitting a package.

For an offline build, set `MARKDOWN_MODE_ARCHIVE` to the pinned tar file
and `HEY_LINT_DIR` to a copy of `test/tmp/downloads/lint` from a completed
bootstrap. The build verifies the checksums before use. To use an existing
Markdown installation, pass `MARKDOWN_MODE_DIR=/path/to/markdown-mode-2.8`.
Set `EMACS` to choose an Emacs executable.

Individual targets are `test`, `compile`, `lint`, `operation-check`, `package`,
and `install-check`; `read-only-check` remains an alias for `operation-check`.
The package archive in `dist/` contains the three runtime libraries,
`LICENSE`, and a generated `hey-pkg.el` derived from the headers in `hey.el`.

Run `make benchmark` to measure normalization, list and thread rendering,
header updates, message navigation, attachment lists, and transport helpers.
List workloads cover cold and warm rendering, refresh status, page appends,
browsing 100 consecutive pages, and rendering labeled rows in a narrow
window. Thread workloads cover the first 40 lines of single messages around
3, 10, and 32 KiB, the first screen of a long conversation, cursor movement
over prose, and reopening a conversation before and after a reply arrives.
It uses compiled package code and synthetic data, starts no subprocesses, and
reports the median of five samples with garbage collection included. Timings
are diagnostic, with no pass/fail threshold, and exclude CLI and network latency.

To try the interface with sample mail, run this from the checkout after
`make bootstrap`:

```sh
emacs -Q -L test/tmp/elpa/markdown-mode-2.8 -L . \
  -l test/hey-demo.el -f hey-demo
```

The demo needs no HEY installation or credentials and uses no subprocesses or
network. Marking read changes only the demo's sample mail. It lists sample
attachments but does not save them.

Read [AGENTS.md](AGENTS.md) for contribution guidelines. Include Emacs and
HEY CLI versions in bug reports, and use synthetic or sanitized examples
instead of private mail.

## License

`hey.el` is available under the [MIT License](LICENSE).
