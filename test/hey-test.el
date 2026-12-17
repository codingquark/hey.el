;;; hey-test.el --- Fake-backed UI tests for HEY  -*- lexical-binding: t; -*-

;;; Commentary:

;; These tests replace only public named CLI operations and use synthetic
;; envelopes.  They never resolve or invoke an installed HEY executable.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'hey)
(require 'hey-test-helper)

(defconst hey-test--account-envelope
  '(("ok" . t)
    ("data" (("id" . "all") ("name" . "All Accounts"))
            (("id" . "101") ("name" . "Personal")
             ("email" . "reader@example.invalid")))))

(defconst hey-test--auth-envelope
  '(("ok" . t)
    ("data" ("authenticated" . t) ("mail_account" . "101")
            ("install_id" . "discard-me"))))

(defconst hey-test--version-envelope
  '(("ok" . t) ("data" ("version" . "1.4.3") ("source" . "release"))))

(defun hey-test--posting (id topic subject &optional kind)
  "Return a synthetic posting alist with ID, TOPIC, SUBJECT, and KIND."
  `(("id" . ,id) ("topic_id" . ,topic) ("kind" . ,(or kind "topic"))
    ("name" . ,subject) ("seen" . hey-json-false)
    ("creator" ("name" . "Synthetic Sender"))
    ("summary" . "Synthetic summary")
    ("created_at" . "2026-09-03T10:00:00")
    ("folders" (("id" . 11) ("name" . "Planning")))
    ("collections" (("id" . 21) ("name" . "Launch")))
    ("app_url" . ,(and topic (format "https://app.hey.com/topics/%s" topic)))))

(defun hey-test--postings-envelope (postings &optional cursor)
  "Return a synthetic box envelope containing POSTINGS and CURSOR."
  `(("ok" . t)
    ("data" ("postings" ,@postings)
            ,@(when cursor `(("next_page" . ,cursor))))))

(defun hey-test--thread-envelope (&optional notice)
  "Return a synthetic two-entry thread envelope with optional NOTICE."
  `(("ok" . t)
    ("data"
     (("id" . 801) ("created_at" . "2026-09-01 09:10")
      ("creator" ("name" . "Alice Example"))
      ("body" . "# Body heading\n\n[Open](/topics/901).")
      ("body_state" . "hydrated")
      ("app_url" . "https://app.hey.com/topics/901#entry-801"))
     (("id" . 802) ("created_at" . "2026-09-02 10:31")
      ("creator" ("name" . "Bob Example"))
      ("body" . "") ("body_state" . "over_limit")))
    ,@(when notice `(("notice" . ,notice)))))

(defun hey-test--link-thread-envelope (body-markdown)
  "Return a synthetic one-entry thread envelope whose body is BODY-MARKDOWN."
  `(("ok" . t)
    ("data" (("id" . 801)
             ("created_at" . "2026-09-01 09:10")
             ("creator" ("name" . "Alice Example"))
             ("body" . ,body-markdown)
             ("body_state" . "hydrated")
             ("app_url" . "https://app.hey.com/topics/901#entry-801")))))

(defun hey-test--account ()
  "Return the normalized synthetic account used by UI tests."
  (make-hey-account :id "101" :name "Personal"
                    :email "reader@example.invalid"))

(defun hey-test--source (&optional kind id title)
  "Return a synthetic source with KIND, ID, and TITLE."
  (let ((kind (or kind 'box)) (id (or id "imbox")))
    (make-hey-source :key (list kind "101" id) :kind kind
                     :account-id "101" :id id :title (or title "Imbox")
                     :continuation-kind (if (eq kind 'search) 'page 'cursor))))

(defmacro hey-test-with-list (&rest body)
  "Evaluate BODY in a disposable initialized HEY list buffer."
  (declare (indent 0) (debug body))
  `(with-temp-buffer
     (hey-list-mode)
     (setq hey--account (hey-test--account)
           hey--source (hey-test--source))
     ,@body))

(defmacro hey-test-with-thread-body (body-markdown &rest body)
  "Evaluate BODY in a disposable thread buffer holding BODY-MARKDOWN."
  (declare (indent 1) (debug body))
  `(with-temp-buffer
     (hey-thread-mode)
     (setq hey--thread
           (plist-get
            (hey-model-normalize-thread
             (hey-test--link-thread-envelope ,body-markdown)
             (list :account-id "101" :account-name "Personal"
                   :topic-id "901" :subject "Link thread"
                   :source-title "Imbox"))
            :value))
     (hey--render-thread)
     ,@body))

(defun hey-test--point-at-link (label)
  "Move point onto the body link labeled LABEL."
  (goto-char (point-min))
  (search-forward label)
  (forward-char -1))

(ert-deftest hey-ui-modes-are-read-only-and-restrict-markdown-map ()
  (hey-test-with-list
    (should (derived-mode-p 'tabulated-list-mode))
    (should (local-variable-p 'hey--account))
    (should (local-variable-p 'hey--source))
    (should (local-variable-p 'hey--records))
    (should (eq (key-binding (kbd "g")) #'hey-refresh))
    (should-not (lookup-key hey-list-mode-map (kbd "x")))
    (should-not (memq #'hey--track-body-link post-command-hook)))
  (with-temp-buffer
    (hey-thread-mode)
    (should (derived-mode-p 'markdown-view-mode))
    (should buffer-read-only)
    (should-not buffer-file-name)
    (should backup-inhibited)
    (should-not markdown-display-remote-images)
    (should-not markdown-enable-math)
    (should-not markdown-fontify-code-blocks-natively)
    (should-not markdown-mouse-follow-link)
    (should (eq (lookup-key hey-thread-mode-map (kbd "TAB")) #'ignore))
    (should-not (commandp (lookup-key hey-thread-mode-map (kbd "C-c C-c"))))
    (should-not (lookup-key hey-thread-mode-map [mouse-2]))
    (should (eq (key-binding (kbd "RET")) #'hey-follow-link))
    (should (eq (key-binding (kbd "l")) #'hey-show-link))
    (should (eq (key-binding (kbd "c")) #'hey-copy-link))
    (should (eq (key-binding (kbd "?")) #'describe-mode))
    (should (memq #'hey--track-body-link post-command-hook))
    (should (local-variable-p 'post-command-hook))))

(ert-deftest hey-ui-thread-disables-only-inherited-markdown-eldoc ()
  "Keep Markdown's competing URL display out of HEY threads."
  (with-temp-buffer
    (markdown-mode)
    (let ((markdown-hook (copy-sequence eldoc-documentation-functions))
          (default-hook (copy-sequence
                         (default-value 'eldoc-documentation-functions))))
      (should (memq #'markdown-eldoc-function markdown-hook))
      (with-temp-buffer
        (hey-thread-mode)
        (should-not (memq #'markdown-eldoc-function
                          eldoc-documentation-functions))
        (should (memq #'hey--track-body-link post-command-hook)))
      (should (equal eldoc-documentation-functions markdown-hook))
      (should (equal (default-value 'eldoc-documentation-functions)
                     default-hook))))
  (with-temp-buffer
    (markdown-mode)
    (should (memq #'markdown-eldoc-function eldoc-documentation-functions))
    (should-not (memq #'hey--track-body-link post-command-hook))))

(ert-deftest hey-ui-list-highlights-current-row-with-theme-face ()
  (let ((hey-highlight-current-row t))
    (hey-test-with-list
      (should (local-variable-p 'hl-line-mode))
      (should hl-line-mode)
      (should (eq hl-line-face 'hl-line))))
  (let ((hey-highlight-current-row nil))
    (hey-test-with-list
      (should (local-variable-p 'hl-line-mode))
      (should-not hl-line-mode))))

(defconst hey-test--header-faces
  '(hey-header-account-face
    hey-header-source-face
    hey-header-subject-face
    hey-header-count-face
    hey-header-updated-face
    hey-header-separator-face
    hey-header-status-face
    hey-header-warning-face
    hey-header-error-face)
  "Package-owned faces for the elements of a HEY header line.")

(ert-deftest hey-ui-defines-theme-native-semantic-faces ()
  (dolist (face (append '(hey-unseen-face
                          hey-date-face
                          hey-label-face
                          hey-collection-face
                          hey-thread-subject-face
                          hey-metadata-label-face
                          hey-status-face
                          hey-warning-face
                          hey-error-face)
                        hey-test--header-faces))
    (should (facep face))
    (should (eq (face-attribute face :foreground nil nil) 'unspecified))
    (should (eq (face-attribute face :background nil nil) 'unspecified)))
  (should (eq (face-attribute 'hey-unseen-face :inherit) 'bold))
  (should (eq (face-attribute 'hey-label-face :inherit) 'shadow))
  (should (eq (face-attribute 'hey-collection-face :inherit)
              'font-lock-constant-face))
  (should (eq (face-attribute 'hey-warning-face :inherit) 'warning))
  (should (eq (face-attribute 'hey-error-face :inherit) 'error)))

(ert-deftest hey-ui-header-faces-layer-onto-header-line ()
  "Inherit `header-line' so element faces keep the theme's header."
  (dolist (face hey-test--header-faces)
    (should (facep face))
    (should (memq 'header-line
                  (ensure-list (face-attribute face :inherit))))
    (should (eq (face-attribute face :foreground nil nil) 'unspecified))
    (should (eq (face-attribute face :background nil nil) 'unspecified)))
  (pcase-dolist (`(,face . ,inherits)
                  '((hey-header-account-face header-line)
                    (hey-header-source-face mode-line-buffer-id header-line)
                    (hey-header-subject-face hey-thread-subject-face header-line)
                    (hey-header-count-face header-line)
                    (hey-header-updated-face shadow header-line)
                    (hey-header-separator-face shadow header-line)
                    (hey-header-status-face hey-status-face header-line)
                    (hey-header-warning-face hey-warning-face header-line)
                    (hey-header-error-face hey-error-face header-line)))
    (should (equal (ensure-list (face-attribute face :inherit))
                   inherits)))
  ;; The brand element is gone, so no header face remains to wear it.
  (should-not (facep 'hey-header-brand-face)))

(ert-deftest hey-ui-thread-states-use-semantic-faces ()
  (with-temp-buffer
    (hey-thread-mode)
    (hey--render-thread-state "Loading HEY thread…")
    (should (eq (get-text-property (point-min) 'face) 'hey-status-face))
    (hey--render-thread-state "HEY could not load this thread: Offline"
                              'hey-error-face)
    (should (eq (get-text-property (point-min) 'face) 'hey-error-face))))

(ert-deftest hey-ui-renders-loading-empty-stale-and-error-states ()
  (hey-test-with-list
    (setq hey--loading t)
    (hey--render-list)
    (should (string-match-p "Loading HEY mail" (buffer-string)))
    (goto-char (point-min))
    (search-forward "Loading HEY mail")
    (should (eq (get-text-property (match-beginning 0) 'face)
                'hey-status-face))
    (setq hey--loading nil hey--records nil)
    (setf (hey-source-exhausted hey--source) t)
    (hey--render-list)
    (should (string-match-p "No mail in this source" (buffer-string)))
    (setq hey--records
          (plist-get (hey-model-normalize-postings
                      (hey-test--postings-envelope
                       (list (hey-test--posting 501 901 "Status row")))
                      (hey-test--source))
                     :value)
          hey--stale t
          hey--error (make-hey-error :category 'network :message "Offline"))
    (hey--render-list)
    (should (string-match-p "Showing stale results" (buffer-string)))
    (goto-char (point-min))
    (search-forward "Showing stale results")
    (should (eq (get-text-property (match-beginning 0) 'face)
                'hey-error-face))
    (let* ((header (hey--status-header))
           (stale-start (string-match "stale" header)))
      (should stale-start)
      ;; The header wears the header-layered face, not the body face.
      (should (eq (get-text-property stale-start 'face header)
                  'hey-header-error-face)))))

(ert-deftest hey-ui-list-errors-show-recovery-hints-with-and-without-stale-rows ()
  (dolist (case hey-test-recovery-cases)
    (dolist (stale '(nil t))
      (hey-test-with-fake (list :scenario (car case))
        (hey-test-with-list
          (let ((records
                 (and stale
                      (plist-get
                       (hey-model-normalize-postings
                        (hey-test--postings-envelope
                         (list (hey-test--posting 501 901 "Retained row")))
                        hey--source)
                       :value))))
            (setq hey--records records)
            (hey-refresh)
            (hey-test-await (lambda () (not hey--loading)))
            (should (eq hey--records records))
            (should (eq hey--stale stale))
            (should (string-match-p (regexp-quote (nth 2 case)) (buffer-string)))
            (should-not (string-match-p "Press g to retry" (buffer-string)))
            (when stale
              (should (string-match-p "Showing stale results" (buffer-string))))))))))

(ert-deftest hey-ui-list-errors-without-hints-keep-retry-guidance ()
  (dolist (hint '(nil "" " \t " 123))
    (hey-test-with-list
      (setq hey--error (make-hey-error :category 'network :message "Offline"
                                      :hint hint))
      (hey--render-list)
      (should (string-match-p "Offline\n\nPress g to retry\\." (buffer-string))))))

(ert-deftest hey-ui-thread-errors-show-recovery-hints ()
  (dolist (case hey-test-recovery-cases)
    (hey-test-with-fake (list :scenario (car case))
      (save-window-excursion
        (hey-test-with-list
          (let ((posting
                 (car (plist-get
                       (hey-model-normalize-postings
                        (hey-test--postings-envelope
                         (list (hey-test--posting 501 901 "Unavailable thread")))
                        hey--source)
                       :value)))
                thread-buffer)
            (unwind-protect
                (progn
                  (hey--open-thread posting 'same-window)
                  (setq thread-buffer (current-buffer))
                  (hey-test-await (lambda () (not hey--loading)))
                  (should (derived-mode-p 'hey-thread-mode))
                  (should (string-match-p "HEY could not load this thread"
                                          (buffer-string)))
                  (should (string-match-p (regexp-quote (nth 2 case))
                                          (buffer-string))))
              (when (buffer-live-p thread-buffer) (kill-buffer thread-buffer)))))))))

(ert-deftest hey-ui-malformed-empty-response-is-not-presented-as-empty-mail ()
  (hey-test-with-list
    (setq hey--operation-overrides
          `((hey-cli-box-view
             . ,(lambda (_account _box _page _owner _key _generation success _failure)
                  (funcall success '(("ok" . t) ("data" ("wrong"))))))))
    (hey-refresh)
    (should hey--warnings)
    (should (string-match-p "no usable rows" (buffer-string)))
    (should-not (string-match-p "No mail in this source" (buffer-string)))))

(ert-deftest hey-ui-responsive-layout-never-issues-transport-I/O ()
  (hey-test-with-list
    (let ((calls 0))
      (setq hey--records
            (plist-get (hey-model-normalize-postings
                        (hey-test--postings-envelope
                         (list (hey-test--posting 501 901 "Responsive")))
                        hey--source)
                       :value)
            hey--operation-overrides
            `((hey-cli-box-view . ,(lambda (&rest _args) (cl-incf calls)))))
      (hey--resize-buffer 130)
      (should (eq hey--layout 'wide))
      (should (= (length (cadar (hey--tabulated-entries)))
                 (length tabulated-list-format)))
      (cl-letf (((symbol-function 'hey-model--row-memberships)
                 (lambda (&rest _) (ert-fail "Formatted a hidden membership column"))))
        (hey--resize-buffer 70))
      (should (eq hey--layout 'narrow))
      (should (= (length (cadar (hey--tabulated-entries)))
                 (length tabulated-list-format)))
      (hey--resize-buffer 40)
      (should (eq hey--layout 'minimal))
      (should (= (length (cadar (hey--tabulated-entries)))
                 (length tabulated-list-format)))
      (should (= calls 0)))))

(defun hey-test--column-width (name)
  "Return the configured width for column NAME."
  (cadr (cl-find name tabulated-list-format :key #'car :test #'equal)))

(defun hey-test--configured-table-width ()
  "Return the total configured table width including padding."
  (+ tabulated-list-padding
     (max 0 (1- (length tabulated-list-format)))
     (cl-loop for column across tabulated-list-format sum (cadr column))))

(defun hey-test--column-start (name)
  "Return the rendered column offset where table column NAME begins."
  (let ((start tabulated-list-padding))
    (cl-loop for column across tabulated-list-format
             while (not (equal (car column) name))
             do (cl-incf start (1+ (cadr column))))
    start))

(defun hey-test--rendered-row-line ()
  "Return the first rendered table row as a string."
  (goto-char (point-min))
  (while (and (not (eobp)) (null (tabulated-list-get-id)))
    (forward-line 1))
  (buffer-substring (line-beginning-position) (line-end-position)))

(defun hey-test--records-from (&rest postings)
  "Return normalized records for synthetic POSTINGS."
  (plist-get (hey-model-normalize-postings
              (hey-test--postings-envelope postings) hey--source)
             :value))

(ert-deftest hey-ui-status-header-leads-with-account-or-source ()
  "Open every list layout with account or source, never the package name."
  (hey-test-with-list
    (setq hey--records (hey-test--records-from
                        (hey-test--posting 501 901 "Header row"))
          hey--last-refreshed nil)
    (dolist (case '((130 . "Personal · Imbox · 1/1 · up to date")
                    (90 . "Personal · Imbox · 1/1 · up to date")
                    (70 . "Imbox · 1/1 · up to date")
                    (40 . "Imbox · 1/1 · up to date")))
      (hey--render-list nil (car case))
      (should (equal (hey--status-header) (cdr case)))
      ;; An absent status word or refresh time leaves no dangling separator.
      (dolist (state (list (list nil nil)
                           (list t nil)
                           (list nil '("malformed row"))))
        (let ((hey--loading (car state))
              (hey--warnings (cadr state)))
          (let ((header (hey--status-header)))
            (should-not (string-prefix-p "HEY" header))
            (should-not (string-prefix-p " · " header))
            (should-not (string-suffix-p " · " header))
            (should-not (string-match-p " ·  · " header))))))))

(defun hey-test--header-face (header text)
  "Return the face of the first TEXT occurrence in HEADER."
  (should (string-match (regexp-quote text) header))
  (get-text-property (match-beginning 0) 'face header))

(ert-deftest hey-ui-status-header-faces-each-element ()
  "Wear a distinct package-owned face on every list-header element."
  (hey-test-with-list
    (setq hey--records (hey-test--records-from
                        (hey-test--posting 501 901 "Header row"))
          hey--last-refreshed (encode-time 0 0 11 3 9 2026))
    (hey--render-list nil 130)
    (let ((header (hey--status-header)))
      (dolist (case '(("Personal" . hey-header-account-face)
                      ("Imbox" . hey-header-source-face)
                      ("1/1" . hey-header-count-face)
                      ("up to date" . hey-header-status-face)
                      (" · " . hey-header-separator-face)))
        (should (eq (hey-test--header-face header (car case)) (cdr case))))
      (should (string-match "updated [0-9][0-9]:[0-9][0-9]" header))
      (should (eq (get-text-property (match-beginning 0) 'face header)
                  'hey-header-updated-face)))))

(ert-deftest hey-ui-status-header-formats-only-visible-refresh-times ()
  "Format the refresh time only in the wide list header."
  (hey-test-with-list
    (let ((hey--last-refreshed (encode-time 0 0 11 3 9 2026))
          calls)
      (cl-letf (((symbol-function 'format-time-string)
                 (lambda (format time)
                   (push (list format time) calls)
                   "updated 11:00")))
        (dolist (layout '(minimal narrow medium))
          (let ((hey--layout layout))
            (should-not (string-match-p "updated" (hey--status-header)))))
        (should-not calls)
        (let ((hey--layout 'wide))
          (should (string-match-p "updated 11:00" (hey--status-header))))
        (should (equal calls (list (list "updated %R" hey--last-refreshed))))))))

(ert-deftest hey-ui-status-header-state-face-preserves-severity-precedence ()
  "Let a failure outrank a partial-result warning in the header state."
  (hey-test-with-list
    (setq hey--records (hey-test--records-from
                        (hey-test--posting 501 901 "Header row")))
    (hey--render-list nil 130)
    (let ((failure (make-hey-error :category 'network :message "Offline")))
      (dolist (case (list (list nil nil nil "up to date"
                                'hey-header-status-face)
                          (list nil nil '("malformed row")
                                "up to date, partial"
                                'hey-header-warning-face)
                          (list failure t nil "stale"
                                'hey-header-error-face)
                          (list failure nil '("malformed row")
                                "error, partial"
                                'hey-header-error-face)))
        (pcase-let ((`(,error ,stale ,warnings ,text ,face) case))
          (let ((hey--error error)
                (hey--stale stale)
                (hey--warnings warnings)
                (hey--loading nil))
            (let ((header (hey--status-header)))
              (should (eq (hey-test--header-face header text) face))
              (when (string-match-p ", " text)
                ;; One state element carries one face across its parts.
                (should (eq (hey-test--header-face header
                                              (car (split-string text ", ")))
                            face))))))))
    ;; An unconsumed next page contributes no status word of its own.
    (let ((hey--warnings '("malformed row"))
          (hey--source (hey-test--source)))
      (setf (hey-source-continuation hey--source) "synthetic-cursor")
      (let ((header (hey--status-header)))
        (should-not (string-match-p "up to date" header))
        (should (eq (hey-test--header-face header "partial")
                    'hey-header-warning-face))))))

(defun hey-test--thread-header (width &optional subject)
  "Return the thread header for SUBJECT at window WIDTH.
Default SUBJECT to the synthetic subject; an empty string omits it."
  (with-temp-buffer
    (hey-thread-mode)
    (setq hey--thread
          (plist-get
           (hey-model-normalize-thread
            (hey-test--thread-envelope)
            (list :account-id "101" :account-name "Personal"
                  :topic-id "901" :subject (or subject "Design review moved")
                  :source-title "Imbox"))
           :value))
    (cl-letf (((symbol-function 'hey--minimum-window-width)
               (lambda () width)))
      (hey--thread-header))))

(defun hey-test--assert-no-package-name (header)
  "Fail unless HEADER names its content rather than the package."
  (let ((case-fold-search nil))
    (should-not (string-match-p "HEY" header))))

(ert-deftest hey-ui-thread-header-leads-with-account-or-source ()
  "Open every thread layout with account or source, never the package name."
  (dolist (case '((120 . "Personal · Imbox · Design review moved · 2 shown")
                  (80 . "Personal · Imbox · 2 shown")
                  (50 . "Imbox · 2 shown")))
    (should (equal (substring-no-properties
                    (hey-test--thread-header (car case)))
                   (cdr case)))))

(ert-deftest hey-ui-thread-header-faces-each-element ()
  "Wear a distinct package-owned face on every thread-header element."
  (let ((header (hey-test--thread-header 120)))
    (dolist (case '(("Personal" . hey-header-account-face)
                    ("Imbox" . hey-header-source-face)
                    ("Design review moved" . hey-header-subject-face)
                    ("2 shown" . hey-header-count-face)
                    (" · " . hey-header-separator-face)))
      (should (eq (hey-test--header-face header (car case)) (cdr case)))))
  (with-temp-buffer
    (hey-thread-mode)
    (let ((hey--loading t))
      (should (equal (substring-no-properties (hey--thread-header))
                     "loading"))
      (should (eq (hey-test--header-face (hey--thread-header) "loading")
                  'hey-header-status-face)))
    (should (equal (substring-no-properties (hey--thread-header)) "error"))
    (should (eq (hey-test--header-face (hey--thread-header) "error")
                'hey-header-error-face))))

(ert-deftest hey-ui-thread-header-omits-an-absent-subject ()
  "Omit an absent subject instead of leaving a separator pair."
  (let ((header (hey-test--thread-header 120 "")))
    (should (equal (substring-no-properties header)
                   "Personal · Imbox · 2 shown"))
    (should-not (string-match-p " ·  · " header))))

(ert-deftest hey-ui-headers-never-name-the-package ()
  "Name content, never the product, in every list and thread header state."
  (hey-test-with-list
    (setq hey--records (hey-test--records-from
                        (hey-test--posting 501 901 "Header row"))
          hey--last-refreshed (encode-time 0 0 11 3 9 2026))
    (let ((failure (make-hey-error :category 'network :message "Offline")))
      (dolist (width '(130 90 70 40))
        (hey--render-list nil width)
        (dolist (state (list (list nil nil nil nil)
                             (list nil t nil nil)
                             (list failure nil nil nil)
                             (list failure nil nil t)
                             (list nil nil '("malformed row") nil)))
          (pcase-let ((`(,error ,loading ,warnings ,stale) state))
            (let ((hey--error error)
                  (hey--loading loading)
                  (hey--warnings warnings)
                  (hey--stale stale))
              (hey-test--assert-no-package-name (hey--status-header))))))))
  (dolist (width '(120 80 50))
    (hey-test--assert-no-package-name (hey-test--thread-header width)))
  (with-temp-buffer
    (hey-thread-mode)
    (let ((hey--loading t))
      (hey-test--assert-no-package-name (hey--thread-header)))
    (hey-test--assert-no-package-name (hey--thread-header))))

(ert-deftest hey-ui-narrow-layout-leaves-the-right-gutter ()
  (hey-test-with-list
    (dolist (width '(58 40))
      (hey--resize-buffer width)
      (should (= (hey-test--configured-table-width)
                 (- width hey--list-right-gutter))))))

(ert-deftest hey-ui-empty-memberships-expand-subject-to-its-cap ()
  (hey-test-with-list
    (let ((raw (copy-tree
                (hey-test--posting 501 901
                                   "A subject that can stay visible"))))
      (setf (alist-get "folders" raw nil nil #'equal) nil
            (alist-get "collections" raw nil nil #'equal) nil)
      (setq hey--records
            (plist-get (hey-model-normalize-postings
                        (hey-test--postings-envelope (list raw))
                        hey--source)
                       :value))
      (hey--render-list nil 130)
      (should-not (cl-find "Labels / collections" tabulated-list-format
                           :key #'car :test #'equal))
      (should (equal (mapcar #'car (append tabulated-list-format nil))
                     '("Subject" "Sender" "When")))
      (should (= (length (cadar (hey--tabulated-entries))) 3))
      (should (= (hey-test--column-width "Subject") 70))
      (should (= (hey-test--column-width "Sender") 24))
      (should (= (hey-test--column-width "When") 12))
      (should (= (hey-test--configured-table-width) 110))
      (should (< (hey-test--configured-table-width) 130)))))

(ert-deftest hey-ui-populated-memberships-retain-their-column ()
  (hey-test-with-list
    (setq hey--records
          (plist-get (hey-model-normalize-postings
                      (hey-test--postings-envelope
                       (list (hey-test--posting 501 901 "Memberships")))
                      hey--source)
                     :value))
    (hey--render-list nil 130)
    (should (equal (mapcar #'car (append tabulated-list-format nil))
                   '("Subject" "Sender" "Labels / collections"
                     "When")))
    (should (= (length (cadar (hey--tabulated-entries))) 4))
    (should (= (hey-test--column-width "Subject") 70))
    (should (= (hey-test--column-width "Sender") 21))
    (should (= (hey-test--column-width "When") 12))
    (should (= (hey-test--configured-table-width) 128))))

(ert-deftest hey-ui-layouts-keep-subject-first-with-time-at-end ()
  (hey-test-with-list
    (setq hey--records
          (plist-get (hey-model-normalize-postings
                      (hey-test--postings-envelope
                       (list (hey-test--posting 501 901 "Subject")))
                      hey--source)
                     :value))
    (dolist (case '((130 . ("Subject" "Sender" "Labels / collections"
                            "When"))
                    (90 . ("Subject" "Sender" "Labels / collections"
                           "When"))
                    (70 . ("Subject" "Sender" "When"))
                    (40 . ("Subject" "When"))))
      (hey--render-list nil (car case))
      (should (equal (mapcar #'car (append tabulated-list-format nil))
                     (cdr case)))
      (should (= (hey-test--column-width "When") 12))
      (should (= (hey-test--configured-table-width)
                 (- (car case) hey--list-right-gutter))))))

(ert-deftest hey-ui-when-column-keeps-its-width-and-the-table-fits ()
  (hey-test-with-list
    (setq hey--records (hey-test--records-from
                        (hey-test--posting 501 901 "Subject")))
    (dolist (width '(40 58 70 90 110 130 160 240))
      (hey--render-list nil width)
      (should (= (hey-test--column-width "When") 12))
      (should (<= (hey-test--column-width "Subject")
                  hey-list-subject-max-width))
      (should (<= (hey-test--configured-table-width)
                  (- width hey--list-right-gutter))))
    (dolist (width '(160 240))
      (hey--render-list nil width)
      (should (= (hey-test--column-width "Subject") 70))
      (should (= (hey-test--column-width "Sender") 24))
      (should (= (hey-test--configured-table-width) 131))
      (should (< (hey-test--configured-table-width) width)))))

(ert-deftest hey-ui-list-reserves-a-right-gutter-and-its-column-floors ()
  (hey-test-with-list
    (setq hey--records (hey-test--records-from
                        (hey-test--posting 501 901 "Gutter row")))
    (dolist (width '(40 58 70 90 130))
      (hey--render-list nil width)
      (should (= (hey-test--configured-table-width)
                 (- width hey--list-right-gutter)))
      (should (= (length (hey-test--rendered-row-line))
                 (- width hey--list-right-gutter))))
    ;; Minimal layout floors: padding, one Subject column, one gap, and the
    ;; fixed When column.  Below that the gutter yields to the floors.
    (dolist (width '(18 16 14))
      (hey--render-list nil width)
      (should (= (hey-test--configured-table-width) 16))
      (should (= (hey-test--column-width "Subject") 1))
      (should (= (hey-test--column-width "When") 12)))))

(ert-deftest hey-ui-long-memberships-stay-inside-their-column ()
  (hey-test-with-list
    (let ((raw (copy-tree (hey-test--posting 501 901 "Memberships"))))
      (setf (alist-get "folders" raw nil nil #'equal)
            '((("id" . 11) ("name" . "Receipts"))
              (("id" . 12) ("name" . "Travel"))
              (("id" . 13) ("name" . "Invoices")))
            (alist-get "collections" raw nil nil #'equal)
            '((("id" . 21) ("name" . "Launch Pad"))))
      (setq hey--records (hey-test--records-from raw))
      (dolist (width '(90 130))
        (hey--render-list nil width)
        (let* ((line (hey-test--rendered-row-line))
               (cell (aref (cadar (hey--tabulated-entries)) 2)))
          (should (= (length line) (- width hey--list-right-gutter)))
          (should (= (string-width cell)
                     (hey-test--column-width "Labels / collections")))
          (should (string-match-p "Invoices"
                                  (get-text-property 0 'help-echo cell)))
          (should (string-match-p "Launch Pad"
                                  (get-text-property 0 'help-echo cell))))))))

(ert-deftest hey-ui-capped-list-places-when-after-sender-not-the-window ()
  (hey-test-with-list
    (let ((raw (copy-tree (hey-test--posting 501 901 "Settlement reminder"))))
      (setf (alist-get "folders" raw nil nil #'equal) nil
            (alist-get "collections" raw nil nil #'equal) nil)
      (setq hey--records (hey-test--records-from raw))
      (hey--render-list nil 160)
      (let* ((line (hey-test--rendered-row-line))
             (entry (tabulated-list-get-entry))
             (date-index
              (cl-position "When" tabulated-list-format
                           :key #'car :test #'equal))
             (timestamp
              (substring-no-properties (aref entry date-index))))
        (should (= (length line) (hey-test--configured-table-width)))
        (should (< (length line) 160))
        (should (equal (substring line (hey-test--column-start "When"))
                       (format "%12s" timestamp)))
        (should (equal (substring line
                                  (hey-test--column-start "Sender")
                                  (hey-test--column-start "When"))
                       (format "%-25s" "Synthetic Sender")))))))

(ert-deftest hey-ui-wide-layout-caps-subject-width-with-full-help ()
  (hey-test-with-list
    (let* ((subject (make-string 120 ?S))
           (raw (copy-tree (hey-test--posting 501 901 subject))))
      (setf (alist-get "folders" raw nil nil #'equal) nil
            (alist-get "collections" raw nil nil #'equal) nil)
      (setq hey--records
            (plist-get (hey-model-normalize-postings
                        (hey-test--postings-envelope (list raw))
                        hey--source)
                       :value))
      (hey--render-list nil 130)
      (let* ((row (cadar (hey--tabulated-entries)))
             (subject-index
              (cl-position "Subject" tabulated-list-format
                           :key #'car :test #'equal))
             (date-format
              (cl-find "When" tabulated-list-format
                       :key #'car :test #'equal))
             (subject-cell (aref row subject-index)))
        (should (= (string-width subject-cell) 70))
        (should (plist-get (nthcdr 3 date-format) :right-align))
        (should (= (cadr date-format) 12))
        (should (= (hey-test--configured-table-width) 110))
        (should-not (cl-find "Summary" tabulated-list-format
                             :key #'car :test #'equal))
        (should (equal (get-text-property 0 'help-echo subject-cell)
                       (concat "Subject: ● " subject)))))))

(ert-deftest hey-ui-flexible-column-width-caps-are-customizable ()
  (let ((hey-list-subject-max-width 48)
        (hey-list-sender-max-width 20))
    (hey-test-with-list
      (setq hey--records
            (plist-get (hey-model-normalize-postings
                        (hey-test--postings-envelope
                         (list (hey-test--posting 501 901 "Subject")))
                        hey--source)
                       :value))
      (hey--render-list nil 200)
      (should (= (hey-test--column-width "Subject") 48))
      (should (= (hey-test--column-width "Sender") 20))
      (should (= (hey-test--column-width "When") 12))
      (should (= (hey-test--configured-table-width) 105))
      (should (< (hey-test--configured-table-width) 200)))))

(ert-deftest hey-ui-wide-layout-caps-sender-width-with-full-help ()
  (hey-test-with-list
    (let* ((sender (make-string 60 ?A))
           (raw (copy-tree (hey-test--posting 501 901 "Subject"))))
      (setf (alist-get "name" (alist-get "creator" raw nil nil #'equal)
                       nil nil #'equal)
            sender)
      (setq hey--records
            (plist-get (hey-model-normalize-postings
                        (hey-test--postings-envelope (list raw))
                        hey--source)
                       :value))
      (hey--render-list nil 200)
      (let* ((row (cadar (hey--tabulated-entries)))
             (sender-index
              (cl-position "Sender" tabulated-list-format
                           :key #'car :test #'equal))
             (sender-cell (aref row sender-index)))
        (should (= (string-width sender-cell) 24))
        (should (equal (get-text-property 0 'help-echo sender-cell)
                       (concat "Sender: " sender)))))))

(ert-deftest hey-ui-bundle-annotation-survives-column-projection ()
  (hey-test-with-list
    (let ((raw (copy-tree (hey-test--posting 502 nil "Bundle" "bundle"))))
      (setf (alist-get "folders" raw nil nil #'equal) nil
            (alist-get "collections" raw nil nil #'equal) nil)
      (setq hey--records
            (plist-get (hey-model-normalize-postings
                        (hey-test--postings-envelope (list raw))
                        hey--source)
                       :value))
      (hey--render-list nil 130)
      (let* ((entry (car (hey--tabulated-entries)))
             (row (cadr entry))
             (subject-index
              (cl-position "Subject" tabulated-list-format
                           :key #'car :test #'equal)))
        (should (= (length row) (length tabulated-list-format)))
        (should (string-match-p "◇ Bundle"
                                (aref row subject-index)))))))

(ert-deftest hey-ui-formats-all-list-dates-at-one-current-time ()
  (hey-test-with-list
    (setq hey--records
          (plist-get (hey-model-normalize-postings
                      (hey-test--postings-envelope
                       (list (hey-test--posting 501 901 "First")
                             (hey-test--posting 502 902 "Second")))
                      hey--source)
                     :value))
    (let ((calls 0)
          (now (encode-time 0 0 12 3 9 2026)))
      (cl-letf (((symbol-function 'current-time)
                 (lambda () (cl-incf calls) now)))
        (let ((entries (hey--tabulated-entries)))
          (should (= calls 1))
          (let* ((date-index
                  (cl-position "When" tabulated-list-format
                               :key #'car :test #'equal))
                 (date (aref (cadar entries) date-index)))
            (should (equal (substring-no-properties date) "10:00"))
            (should (eq (get-text-property 0 'face date) 'hey-date-face))
            (should (equal (get-text-property 0 'help-echo date)
                           "2026-09-03T10:00:00"))))))))

(ert-deftest hey-ui-refresh-and-revert-share-the-same-funnel ()
  (hey-test-with-list
    (let ((calls 0))
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_account _box page _owner _key _generation success _failure)
                    (cl-incf calls)
                    (should-not page)
                    (funcall success
                             (hey-test--postings-envelope
                              (list (hey-test--posting 501 901 "Fresh"))))))))
      (hey-refresh)
      (should (= calls 1))
      (should (= (length hey--records) 1))
      (should (equal (hey-posting-subject (car hey--records)) "Fresh"))
      (funcall revert-buffer-function nil nil)
      (should (= calls 2)))))

(ert-deftest hey-ui-feed-shows-pages-progressively-and-keeps-the-last-page-whole ()
  "Show early rows while fetching and leave the next cursor for manual use."
  (hey-test-with-list
    (let (pages success)
      (setq hey--source (hey-test--source 'box "feedbox" "Newsletters")
            hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_a _box page _owner _key _gen ok _bad)
                    (push page pages)
                    (setq success ok)
                    nil))))
      (cl-flet ((deliver (ids cursor)
                  (funcall success
                           (hey-test--postings-envelope
                            (mapcar (lambda (id) (hey-test--posting id id "Mail"))
                                    ids)
                            cursor))))
        (hey-refresh)
        (should (equal pages '(nil)))
        (deliver '(1 2) "p2")
        (should (equal pages '("p2" nil)))
        (should hey--loading)
        (hey-next-row)
        (should (equal (tabulated-list-get-id) '("101" "2")))
        (deliver '(2 3 4 5 6 7 8 9) "p3")
        (should (= (length hey--records) 9))
        (should (equal pages '("p3" "p2" nil)))
        (deliver '(10 11) "p4")
        (should (= (length hey--records) 11))
        (should-not hey--loading)
        (should (equal (tabulated-list-get-id) '("101" "2")))
        (should (string-match-p "\\[Load more\\]" (buffer-string)))
        (hey-load-more)
        (deliver '(12) "p5")
        (should (equal pages '("p4" "p3" "p2" nil)))
        (should (= (length hey--records) 12))
        (should-not hey--loading)))))

(ert-deftest hey-ui-feed-formats-ten-rows-on-five-short-pages ()
  "Stop at ten rows and format each posting once."
  (hey-test-with-list
    (let ((formatter (symbol-function 'hey--row-vector))
          pages formatted)
      (setq hey--source (hey-test--source 'box "feed" "The Feed")
            hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_a _box page _owner _key _gen ok _bad)
                    (let ((id (if page (string-to-number page) 1)))
                      (should (<= id 9))
                      (push page pages)
                      (funcall ok (hey-test--postings-envelope
                                   (list (hey-test--posting id id "First")
                                         (hey-test--posting (1+ id) (1+ id) "Second"))
                                   (number-to-string (+ id 2)))))))))
      (cl-letf (((symbol-function 'hey--row-vector)
                 (lambda (posting now)
                   (push (hey-posting-id posting) formatted)
                   (funcall formatter posting now))))
        (hey-refresh))
      (should (equal (reverse pages) '(nil "3" "5" "7" "9")))
      (should (equal (reverse formatted) (mapcar #'number-to-string (number-sequence 1 10))))
      (should (equal (hey-source-continuation hey--source) "11"))
      (should-not hey--error)
      (should-not hey--loading))))

(ert-deftest hey-ui-feed-stops-on-failure-and-ignores-superseded-pages ()
  "Resolve a numeric Feed by kind and keep background pages session-local."
  (hey-test-with-list
    (let (success failure pages)
      (setq hey--source (hey-test--source 'box "27" "Newsletters")
            hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_a box page _owner _key _gen ok bad)
                    (push (list box page) pages)
                    (setq success ok failure bad)
                    nil))))
      (let ((short-page '(("data" ("kind" . "feedbox")
                                  ("postings" (("id" . 1) ("name" . "First")))
                                  ("next_page" . "p2")))))
        (hey-refresh)
        (funcall success short-page)
        (funcall failure (make-hey-error :category 'network :message "Offline"))
        (should (equal (hey-source-continuation hey--source) "p2"))
        (should (string-match-p "\\[Load more\\]" (buffer-string)))
        (should (= (length hey--records) 1))
        (hey-refresh)
        (funcall success short-page)
        (let ((late success))
          (hey--switch-source (hey-test--source))
          (funcall late short-page)
          (should-not hey--records)
          (funcall success (hey-test--postings-envelope
                            (list (hey-test--posting 50 50 "Imbox")) "more"))
          (should-not hey--loading)
          (should (equal (mapcar #'hey-posting-id hey--records) '("50")))
          (should (equal (reverse pages)
                         '(("27" nil) ("27" "p2") ("27" nil) ("27" "p2")
                           ("imbox" nil)))))))))

(ert-deftest hey-ui-load-more-deduplicates-and-stops-nonadvancing-cursors ()
  (hey-test-with-list
    (let ((responses
           (list
            (hey-test--postings-envelope
             (list (hey-test--posting 501 901 "First")) "cursor-2")
            (hey-test--postings-envelope
             (list (hey-test--posting 501 901 "Duplicate")) "cursor-3"))))
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_account _box _page _owner _key _generation success _failure)
                    (funcall success (pop responses))))))
      (hey-refresh)
      (should (equal (hey-source-continuation hey--source) "cursor-2"))
      (hey-load-more)
      (should (= (length hey--records) 1))
      (should (hey-source-exhausted hey--source))
      (should-not (hey-source-continuation hey--source)))))

(ert-deftest hey-ui-load-more-button-appends-and-anchors-the-last-row ()
  "Append through the footer control without moving the reading position."
  (hey-test-with-list
    (let ((responses
           (list
            (hey-test--postings-envelope
             (list (hey-test--posting 501 901 "First")
                   (hey-test--posting 502 902 "Second"))
             "cursor-3")
            (hey-test--postings-envelope
             (list (hey-test--posting 503 903 "Third")))))
          (pages '()))
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_account _box page _owner _key _generation success _failure)
                    (push page pages)
                    (funcall success (pop responses))))))
      (hey-refresh)
      (should-not (string-match-p "up to date" (hey--status-header)))
      (goto-char (point-min))
      (should (eq (key-binding (kbd "RET")) #'hey-open))
      (should (re-search-forward (regexp-quote "[Load more]") nil t))
      (let ((button (match-beginning 0)))
        (forward-line 1)
        (should (= (point) (point-max)))
        (should (> button (progn (hey--last-row) (point))))
        (should (equal (tabulated-list-get-id) '("101" "502")))
        (goto-char button)
        (should (eq (key-binding (kbd "RET")) #'push-button))
        (should (eq (key-binding [mouse-2]) #'push-button))
        (push-button))
      (should (equal (nreverse pages) (list nil "cursor-3")))
      (should (= (length hey--records) 3))
      (should (equal (tabulated-list-get-id) '("101" "502")))
      (should-not (string-match-p (regexp-quote "[Load more]") (buffer-string)))
      (should (string-match-p "up to date" (hey--status-header))))))

(ert-deftest hey-ui-load-more-button-visibility-follows-pagination-state ()
  "Show the control only when loaded rows can be extended."
  (hey-test-with-list
    (let ((result (hey-model-normalize-postings
                   (hey-test--postings-envelope
                    (list (hey-test--posting 501 901 "Row")) "cursor-2")
                   hey--source)))
      (setq hey--records (plist-get result :value)
            hey--source (plist-get result :source)))
    (should (equal (hey-source-continuation hey--source) "cursor-2"))
    (hey--render-list)
    (should (string-match-p (regexp-quote "[Load more]") (buffer-string)))
    (dolist (state '("loading" "stale" "error" "partial" "up to date"))
      (should-not (string-match-p state (hey--status-header))))
    (let ((hey--loading t))
      (hey--render-list)
      (should-not (string-match-p (regexp-quote "[Load more]") (buffer-string)))
      (should (string-match-p "loading" (hey--status-header))))
    (let ((hey--records nil))
      (hey--render-list)
      (should-not (string-match-p (regexp-quote "[Load more]") (buffer-string))))
    (setf (hey-source-continuation hey--source) nil
          (hey-source-exhausted hey--source) t)
    (hey--render-list)
    (should-not (string-match-p (regexp-quote "[Load more]") (buffer-string)))
    (should (string-match-p "up to date" (hey--status-header)))))

(ert-deftest hey-ui-append-failure-keeps-the-load-more-control ()
  "Keep the control available after a failed append."
  (hey-test-with-list
    (let ((fail-append nil))
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_account _box page _owner _key _generation success failure)
                    (cond
                     ((and page fail-append)
                      (funcall failure
                               (make-hey-error :category 'network
                                               :message "Synthetic offline")))
                     (page
                      (funcall success
                               (hey-test--postings-envelope
                                (list (hey-test--posting 502 902 "Second"))
                                "cursor-3")))
                     (t
                      (funcall success
                               (hey-test--postings-envelope
                                (list (hey-test--posting 501 901 "First"))
                                "cursor-2"))))))))
      (hey-refresh)
      (setq fail-append t)
      (hey-load-more)
      (should (equal (hey-source-continuation hey--source) "cursor-2"))
      (should (string-match-p (regexp-quote "[Load more]") (buffer-string)))
      (setq fail-append nil)
      (hey-load-more)
      (should (= (length hey--records) 2)))))

(ert-deftest hey-ui-ignores-out-of-order-generation-callbacks ()
  (hey-test-with-list
    (let (successes)
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_account _box _page _owner _key _generation success _failure)
                    (push success successes)))))
      (hey-refresh)
      (hey-refresh)
      (funcall (car successes)
               (hey-test--postings-envelope
                (list (hey-test--posting 502 902 "Newest"))))
      (funcall (cadr successes)
               (hey-test--postings-envelope
                (list (hey-test--posting 501 901 "Stale"))))
      (should (equal (mapcar #'hey-posting-subject hey--records) '("Newest"))))))

(ert-deftest hey-ui-starts-at-explicit-account-imbox-without-auth-prompt ()
  (dolist (version '("1.4.3" "1.4.4"))
    (save-window-excursion
      (let ((hey-account "101")
            (hey-test--version-envelope
             `(("ok" . t)
               ("data" ("version" . ,version) ("source" . "release"))))
            calls)
        (cl-letf (((symbol-function 'hey-cli-version)
                   (lambda (_owner _key _generation success _failure)
                     (push 'version calls) (funcall success hey-test--version-envelope)))
                  ((symbol-function 'hey-cli-account-list)
                   (lambda (_owner _key _generation success _failure)
                     (push 'accounts calls) (funcall success hey-test--account-envelope)))
                  ((symbol-function 'hey-cli-auth-status)
                   (lambda (&rest _args) (ert-fail "Explicit account queried auth status")))
                  ((symbol-function 'hey-cli-box-view)
                   (lambda (account box page _owner _key _generation success _failure)
                     (push (list account box page) calls)
                     (funcall success (hey-test--postings-envelope nil)))))
          (unwind-protect
              (progn
                (hey)
                (with-current-buffer (current-buffer)
                  (should (derived-mode-p 'hey-list-mode))
                  (should (equal (hey-account-id hey--account) "101"))
                  (should (equal (hey-source-id hey--source) "imbox")))
                (should (equal (reverse calls)
                               '(version accounts ("101" "imbox" nil)))))
            (dolist (buffer (buffer-list))
              (when (string-prefix-p "*HEY" (buffer-name buffer))
                (kill-buffer buffer)))))))))

(ert-deftest hey-ui-nil-account-resolves-auth-status-before-imbox ()
  (save-window-excursion
    (let ((hey-account nil) calls)
      (cl-letf (((symbol-function 'hey-cli-version)
                 (lambda (_owner _key _generation success _failure)
                   (funcall success hey-test--version-envelope)))
                ((symbol-function 'hey-cli-account-list)
                 (lambda (_owner _key _generation success _failure)
                   (push 'accounts calls)
                   (funcall success hey-test--account-envelope)))
                ((symbol-function 'hey-cli-auth-status)
                 (lambda (_owner _key _generation success _failure)
                   (push 'auth calls) (funcall success hey-test--auth-envelope)))
                ((symbol-function 'hey-cli-box-view)
                 (lambda (_account _box _page _owner _key _generation success _failure)
                   (funcall success (hey-test--postings-envelope nil)))))
        (unwind-protect
            (progn
              (hey)
              (should (equal (hey-account-id hey--account) "101"))
              ;; Calls are pushed, so this proves auth preceded account-list.
              (should (equal calls '(accounts auth))))
          (dolist (buffer (buffer-list))
            (when (string-prefix-p "*HEY" (buffer-name buffer))
              (kill-buffer buffer))))))))

(ert-deftest hey-ui-unavailable-explicit-account-becomes-visible-error ()
  (save-window-excursion
    (let ((hey-account "missing"))
      (cl-letf (((symbol-function 'hey-cli-version)
                 (lambda (_owner _key _generation success _failure)
                   (funcall success hey-test--version-envelope)))
                ((symbol-function 'hey-cli-account-list)
                 (lambda (_owner _key _generation success _failure)
                   (funcall success hey-test--account-envelope))))
        (unwind-protect
            (progn
              (hey)
              (should-not hey--loading)
              (should (hey-error-p hey--error))
              (should (string-match-p "not linked" (buffer-string))))
          (dolist (buffer (buffer-list))
            (when (string-prefix-p "*HEY" (buffer-name buffer))
              (kill-buffer buffer))))))))

(ert-deftest hey-ui-unauthenticated-startup-becomes-visible-error ()
  (save-window-excursion
    (let ((hey-account nil)
          (unauth '(("ok" . t)
                    ("data" ("authenticated" . hey-json-false)
                            ("mail_account" . nil)))))
      (cl-letf (((symbol-function 'hey-cli-version)
                 (lambda (_owner _key _generation success _failure)
                   (funcall success hey-test--version-envelope)))
                ((symbol-function 'hey-cli-account-list)
                 (lambda (&rest _args)
                   (ert-fail "Unauthenticated startup queried accounts")))
                ((symbol-function 'hey-cli-auth-status)
                 (lambda (_owner _key _generation success _failure)
                   (funcall success unauth))))
        (unwind-protect
            (progn
              (hey)
              (should-not hey--loading)
              (should (string-match-p "not authenticated" (buffer-string))))
          (dolist (buffer (buffer-list))
            (when (string-prefix-p "*HEY" (buffer-name buffer))
              (kill-buffer buffer))))))))

(ert-deftest hey-ui-unsupported-cli-version-becomes-visible-error ()
  (dolist (version '("1.4.0" "1.4.1" "1.4.2"))
    (save-window-excursion
      (let ((hey-account "101")
            (old-version
             `(("ok" . t)
               ("data" ("version" . ,version) ("source" . "release")))))
        (cl-letf (((symbol-function 'hey-cli-version)
                   (lambda (_owner _key _generation success _failure)
                     (funcall success old-version)))
                  ((symbol-function 'hey-cli-account-list)
                   (lambda (&rest _args)
                     (ert-fail "Unsupported CLI queried accounts"))))
          (unwind-protect
              (progn
                (hey)
                (should-not hey--loading)
                (should (string-match-p "1.4.3 or newer" (buffer-string))))
            (dolist (buffer (buffer-list))
              (when (string-prefix-p "*HEY" (buffer-name buffer))
                (kill-buffer buffer)))))))))

(ert-deftest hey-ui-missing-executable-remediation-appears-once ()
  "The list shows transport guidance verbatim and one retry instruction."
  (save-window-excursion
    (let ((hey-executable nil)
          (hey-account nil)
          (hey-working-directory
           (file-name-as-directory (make-temp-file "hey-ui-missing-exec-" t))))
      (cl-letf (((symbol-function 'executable-find) (lambda (_command) nil)))
        (unwind-protect
            (progn
              (hey)
              (should (eq (hey-error-category hey--error) 'configuration))
              (should (string-match-p "not found in `exec-path'"
                                      (buffer-string)))
              (should (= 1 (how-many "Press g to retry"))))
          (dolist (buffer (buffer-list))
            (when (string-prefix-p "*HEY" (buffer-name buffer))
              (kill-buffer buffer)))
          (when (file-directory-p hey-working-directory)
            (delete-directory hey-working-directory t)))))))

(ert-deftest hey-ui-synchronous-builder-failure-becomes-visible-error ()
  (hey-test-with-list
    (setq hey--source
          (make-hey-source :key '(box "101" "--help") :kind 'box
                           :account-id "101" :id "--help" :title "Unsafe"
                           :continuation-kind 'cursor)
          hey--operation-overrides nil)
    (hey-refresh)
    (should-not hey--loading)
    (should (hey-error-p hey--error))
    (should (string-match-p "must not begin with a dash" (buffer-string)))))

(ert-deftest hey-ui-source-selectors-use-normalized-inventories ()
  (hey-test-with-list
    (let ((operations nil))
      (setq hey--operation-overrides
            `((hey-cli-box-list
               . ,(lambda (_account _owner _key _generation success _failure)
                    (push 'boxes operations)
                    (funcall success '(("ok" . t)
                                       ("data" (("id" . 2) ("kind" . "feedbox")
                                                ("name" . "The Feed")))))))
              (hey-cli-box-view
               . ,(lambda (_account _id _page _owner _key _generation success _failure)
                    (funcall success (hey-test--postings-envelope nil))))))
      (cl-letf (((symbol-function 'completing-read)
                 (lambda (&rest _args) "The Feed")))
        (hey-choose-box))
      (should (equal operations '(boxes)))
      (should (equal (hey-source-id hey--source) "feedbox")))))

(ert-deftest hey-ui-inventory-failure-keeps-rows-and-marks-them-stale ()
  (hey-test-with-list
    (setq hey--records
          (plist-get (hey-model-normalize-postings
                      (hey-test--postings-envelope
                       (list (hey-test--posting 501 901 "Retained")))
                      hey--source)
                     :value)
          hey--operation-overrides
          `((hey-cli-box-list
             . ,(lambda (_account _owner _key _generation _success failure)
                  (funcall failure
                           (make-hey-error :category 'network
                                           :message "Synthetic offline"))))))
    (hey--render-list)
    (hey-choose-box)
    (should hey--stale)
    (should (= (length hey--records) 1))
    (should (string-match-p "Showing stale results" (buffer-string)))))

(ert-deftest hey-ui-search-buffer-name-and-header-omit-private-query ()
  (hey-test-with-list
    (let ((query "private quarterly secret"))
      (setq hey--operation-overrides
            `((hey-cli-search
               . ,(lambda (_account seen-query _page _owner _key _generation success _failure)
                    (should (equal seen-query query))
                    (funcall success '(("ok" . t) ("data")
                                       ("meta" ("page" . 1))))))))
      (hey-search query)
      (should-not (string-match-p (regexp-quote query) (buffer-name)))
      (should-not (string-match-p (regexp-quote query) (hey--status-header)))
      (should (eq (hey-source-kind hey--source) 'search)))))

(ert-deftest hey-ui-search-rows-suppress-the-unseen-presentation ()
  "A search hit renders without the unseen marker or the unseen face."
  (hey-test-with-list
    (setq hey--operation-overrides
          `((hey-cli-search
             . ,(lambda (_account _query _page _owner _key _generation success _failure)
                  (funcall success
                           '(("ok" . t)
                             ("data"
                              (("topic_id" . 77)
                               ("subject" . "Search hit")
                               ("messages"
                                (("id" . 701)
                                 ("creator" ("name" . "Match"))
                                 ("summary" . "Excerpt")))))
                             ("meta" ("page" . 1))))))))
    (hey-search "private query")
    (should (eq (hey-posting-seen (car hey--records)) 'unknown))
    (hey--render-list nil 130)
    (let* ((row (cadar (hey--tabulated-entries)))
           (subject-index (cl-position "Subject" tabulated-list-format
                                       :key #'car :test #'equal)))
      (should (equal (substring-no-properties (aref row subject-index))
                     "Search hit"))
      (should-not (get-text-property 0 'face (aref row subject-index))))))

(ert-deftest hey-ui-bundle-expands-in-one-stable-buffer ()
  (save-window-excursion
    (hey-test-with-list
      (let* ((result (hey-model-normalize-postings
                      (hey-test--postings-envelope
                       (list (hey-test--posting 502 nil "Bundle" "bundle")))
                      hey--source))
             (origin-buffer (current-buffer))
             (calls 0)
             bundle-buffer)
        (setq hey--records (plist-get result :value)
              hey--operation-overrides
              `((hey-cli-bundle-view
                 . ,(lambda (_account posting-id _page _owner _key _generation success _failure)
                      (should (equal posting-id "502"))
                      (cl-incf calls)
                      (funcall
                       success
                       (hey-test--postings-envelope
                        (list (hey-test--posting
                               510 910 "Contained thread"))))))))
        (hey--render-list)
        (hey-open)
        (setq bundle-buffer (current-buffer))
        (should (equal (buffer-name) "*HEY bundle: 101/502*"))
        (should (eq (hey-source-kind hey--source) 'bundle))
        (should (= (length hey--records) 1))
        (should (eq (hey-posting-kind (car hey--records)) 'thread))
        (with-current-buffer origin-buffer
          (hey-open))
        (should (eq (current-buffer) bundle-buffer))
        (should (= calls 2))
        (should-not (get-buffer "*HEY bundle: 101/502*<2>"))
        (kill-buffer bundle-buffer)))))

(ert-deftest hey-ui-bundle-with-contact-opens-seen-and-unseen-threads ()
  (save-window-excursion
    (hey-test-with-list
      (let* ((raw (hey-test--posting 502 nil "Bundle" "bundle"))
             (origin-buffer (current-buffer))
             (calls 0)
             bundle-buffer)
        (setcdr (assoc-string "creator" raw)
                '(("id" . 51) ("name" . "Synthetic Sender")))
        (setq hey--records
              (plist-get
               (hey-model-normalize-postings
                (hey-test--postings-envelope (list raw)) hey--source)
               :value)
              hey--operation-overrides
              `((hey-cli-contact-threads
                 . ,(lambda (_account contact-id _page _owner _key _generation success _failure)
                      (should (equal contact-id "51"))
                      (cl-incf calls)
                      (funcall
                       success
                       (hey-test--postings-envelope
                        (list (hey-test--posting
                               510 910 "Contained thread"))))))
                (hey-cli-bundle-view
                 . ,(lambda (&rest _arguments)
                      (ert-fail "Bundle unseen fallback was used")))))
        (hey--render-list)
        (hey-open)
        (setq bundle-buffer (current-buffer))
        (should (equal (buffer-name) "*HEY bundle: 101/502*"))
        (should (eq (hey-source-kind hey--source) 'contact-threads))
        (should (= calls 1))
        (should (= (length hey--records) 1))
        (should (equal (hey-posting-topic-id (car hey--records)) "910"))
        (with-current-buffer origin-buffer
          (should (eq (hey-posting-kind (car hey--records)) 'bundle)))
        (kill-buffer bundle-buffer)))))

(ert-deftest hey-ui-thread-rendering-keeps-entry-properties-and-navigation ()
  (save-window-excursion
    (hey-test-with-list
      (setq hey--records
            (plist-get (hey-model-normalize-postings
                        (hey-test--postings-envelope
                         (list (hey-test--posting 501 901 "Thread subject")))
                        hey--source)
                       :value)
            hey--operation-overrides
            `((hey-cli-thread-read
               . ,(lambda (_account topic-id _owner _key _generation success _failure)
                    (should (equal topic-id "901"))
                    (funcall success (hey-test--thread-envelope "Partial read"))))))
      (hey--render-list)
      (hey-open)
      (should (derived-mode-p 'hey-thread-mode))
      (should (string-match-p "Messages shown:[[:space:]]+2" (buffer-string)))
      (should (string-match-p "Notice:[[:space:]]+Partial read" (buffer-string)))
      (goto-char (point-min))
      (re-search-forward "^Subject:[[:space:]]+\\(.+\\)$")
      (should (memq 'hey-metadata-label-face
                    (ensure-list
                     (get-text-property (match-beginning 0) 'face))))
      (should (memq 'hey-thread-subject-face
                    (ensure-list
                     (get-text-property (match-beginning 1) 'face))))
      (let ((starts (hey--entry-starts)))
        (should (= (length starts) 2))
        (goto-char (point-min))
        (hey-next-entry)
        (should (= (point) (car starts)))
        (hey-next-entry)
        (should (= (point) (cadr starts)))
        (hey-previous-entry)
        (should (= (point) (car starts))))
      (kill-buffer (current-buffer)))))

(ert-deftest hey-ui-thread-identifies-senders-and-internal-entries ()
  (with-temp-buffer
    (hey-thread-mode)
    (setq hey--thread
          (plist-get
           (hey-model-normalize-thread
            '(("ok" . t)
              ("data"
               (("id" . 801) ("kind" . "message")
                ("creator" ("name" . "Primary"))
                ("alternative_sender_name" . "Old sender name")
                ("sender" ("name" . "Billing")
                          ("email_address" . "\e[31mbilling@example.invalid\e[0m"))
                ("body" . "Mail from Billing."))
               (("id" . 802) ("kind" . "comment")
                ("creator" ("name" . "Note Author"))
                ("body" . "Internal body."))
               (("id" . 803) ("kind" . "access_notice")
                ("creator" ("name" . "Share Author"))
                ("body" . "Sharing body."))
               (("id" . 804)
                ("creator" ("name" . "Legacy"))
                ("sender" ("name" . "Missing address"))
                ("body" . "Old CLI body."))
               (("id" . 805) ("kind" . "message")
                ("sender" ("email_address" . "alternate@example.invalid")))))
            '(:subject "Synthetic subject" :source-title "Imbox"))
           :value))
    (hey--render-thread)
    (should (equal (hey-thread-senders hey--thread)
                   '("Billing <billing@example.invalid>" "Legacy"
                     "alternate@example.invalid")))
    (should (string-match-p "Messages shown: 3" (buffer-string)))
    (should (string-match-p "3 shown" (hey--thread-header)))
    (should (= (length (hey--entry-starts)) 5))
    (dolist (expected '("## Billing \\<billing@example\\.invalid\\> —"
                        "## Internal note by Note Author —"
                        "## Share notice by Share Author —"
                        "## Legacy —"
                        "## alternate@example\\.invalid —"
                        "Internal body."
                        "Sharing body."))
      (should (string-match-p (regexp-quote expected) (buffer-string))))))

(ert-deftest hey-ui-entry-navigation-respects-boundaries-and-narrowing ()
  "Find adjacent entries without matching body headings or leaving the view."
  (with-temp-buffer
    (insert "Preamble\n" (propertize "#" 'hey-entry-start t)
            " First\n# Body heading\n"
            (propertize "#" 'hey-entry-start 'other)
            " Not an entry\n" (propertize "#" 'hey-entry-start t)
            " Second\nBody\n")
    (let* ((starts (hey--entry-starts))
           (first (car starts))
           (second (cadr starts)))
      (goto-char (point-min))
      (should-error (hey-previous-entry) :type 'user-error)
      (should (= (point) (point-min)))
      (hey-next-entry)
      (should (= (point) first))
      (should-error (hey-previous-entry) :type 'user-error)
      (should (= (point) first))
      (forward-char 1)
      (hey-previous-entry)
      (should (= (point) first))
      (hey-next-entry)
      (should (= (point) second))
      (should-error (hey-next-entry) :type 'user-error)
      (should (= (point) second))
      (hey-previous-entry)
      (should (= (point) first))
      (narrow-to-region (1+ first) (point-max))
      (goto-char (point-min))
      (should-error (hey-previous-entry) :type 'user-error)
      (hey-next-entry)
      (should (= (point) second))
      (should-error (hey-previous-entry) :type 'user-error)
      (goto-char (point-max))
      (should-error (hey-next-entry) :type 'user-error)
      (hey-previous-entry)
      (should (= (point) second)))))

(ert-deftest hey-ui-header-counts-follow-replacements-and-row-edits ()
  "Refresh counts after source replacement, row redraw, and a full render."
  (hey-test-with-list
    (setq hey--records
          (plist-get (hey-model-normalize-postings
                      (hey-test--postings-envelope
                       (list (hey-test--posting 501 901 "Counted")))
                      hey--source) :value))
    (hey--render-list)
    (should (string-match-p "1/1" (hey--status-header)))
    (setf (hey-posting-seen (car hey--records)) 'seen)
    (hey--redraw-postings hey--records)
    (should (string-match-p "0/1" (hey--status-header)))
    (setf (hey-posting-seen (car hey--records)) 'unknown)
    (hey--render-list)
    (should (string-match-p "?/1" (hey--status-header)))
    (setq hey--records (list (copy-hey-posting (car hey--records))))
    (setf (hey-posting-seen (car hey--records)) 'unseen)
    (should (string-match-p "1/1" (hey--status-header)))
    (setq hey--records nil)
    (should (string-match-p "0/0" (hey--status-header)))))

(ert-deftest hey-ui-thread-normalization-warnings-are-visible ()
  (with-temp-buffer
    (hey-thread-mode)
    (setq hey--thread
          (plist-get
           (hey-model-normalize-thread
            '(("ok" . t) ("data" (("body" . "missing id"))))
            (list :account-id "101" :account-name "Personal"
                  :topic-id "901" :subject "Warning"
                  :source-title "Imbox"))
           :value)
          hey--warnings '("Skipped malformed entry"))
    (hey--render-thread)
    (should (string-match-p "malformed thread entries" (buffer-string)))
    (goto-char (point-min))
    (search-forward "malformed thread entries")
    (should (memq 'hey-warning-face
                  (ensure-list
                   (get-text-property (match-beginning 0) 'face))))))

(ert-deftest hey-ui-thread-reuse-rejects-an-out-of-order-callback ()
  (save-window-excursion
    (hey-test-with-list
      (let (successes)
        (setq hey--records
              (plist-get (hey-model-normalize-postings
                          (hey-test--postings-envelope
                           (list (hey-test--posting 501 901 "Thread subject")))
                          hey--source)
                         :value)
              hey--operation-overrides
              `((hey-cli-thread-read
                 . ,(lambda (_account _topic _owner _key _generation success _failure)
                      (push success successes)))))
        (hey--render-list)
        (let ((posting (car hey--records)))
          (hey--open-thread posting 'same-window)
          (with-current-buffer (plist-get hey--origin :list-buffer)
            (hey--open-thread posting 'same-window)))
        (funcall (car successes) (hey-test--thread-envelope "Newest"))
        (funcall (cadr successes) (hey-test--thread-envelope "Stale"))
        (should (equal (hey-thread-notice hey--thread) "Newest"))
        (should (= hey--generation 2))
        (kill-buffer (current-buffer))))))

(ert-deftest hey-ui-restores-origin-row-by-identity ()
  (hey-test-with-list
    (setq hey--records
          (plist-get
           (hey-model-normalize-postings
            (hey-test--postings-envelope
             (list (hey-test--posting 501 901 "First")
                   (hey-test--posting 502 902 "Second")))
            hey--source)
           :value))
    (hey--render-list)
    (let ((list-buffer (current-buffer))
          (origin-source (hey-source-key hey--source)))
      (with-temp-buffer
        (hey-thread-mode)
        (setq hey--origin
              (list :list-buffer list-buffer :source-key origin-source
                    :row-id '("101" "502")))
        (should (hey--restore-origin-point)))
      (should (equal (tabulated-list-get-id) '("101" "502"))))))

(ert-deftest hey-ui-url-handoff-revalidates-stored-targets ()
  (hey-test-with-list
    (setq hey--records
          (plist-get (hey-model-normalize-postings
                      (hey-test--postings-envelope
                       (list (hey-test--posting 501 901 "Link")))
                      hey--source)
                     :value))
    (hey--render-list)
    (let (opened copied)
      (cl-letf (((symbol-function 'browse-url) (lambda (url &rest _) (setq opened url)))
                ((symbol-function 'kill-new) (lambda (url &rest _) (setq copied url))))
        (hey-browse-url)
        (hey-copy-url))
      (should (equal opened "https://app.hey.com/topics/901"))
      (should (equal copied opened)))))

(ert-deftest hey-ui-thread-activation-opens-any-web-link ()
  "Open external and HEY link targets, and no other scheme."
  (hey-test-with-thread-body
      (concat "Read [external-target](https://example.invalid/a?b=1), "
              "[topic-target](/topics/901), or "
              "[local-target](file:///tmp/private).")
    (let (opened copied)
      (cl-letf (((symbol-function 'browse-url)
                 (lambda (url &rest _) (push url opened)))
                ((symbol-function 'kill-new)
                 (lambda (url &rest _) (push url copied))))
        (dolist (label '("external-target" "topic-target"))
          (hey-test--point-at-link label)
          (hey-follow-link))
        (should (equal (reverse opened)
                       '("https://example.invalid/a?b=1"
                         "https://app.hey.com/topics/901")))
        (hey-test--point-at-link "local-target")
        (dolist (command (list #'hey-follow-link #'hey-show-link
                               #'hey-copy-link))
          (should-error (funcall command) :type 'user-error))
        (should (= (length opened) 2))
        (should-not copied)))))

(ert-deftest hey-ui-thread-link-destination-is-shown-and-copied ()
  "Report a link destination on request without recording it in the log."
  (hey-test-with-thread-body
      "Read [external-target](https://example.invalid/annual#q=1)."
    (let (copied messages logged)
      (cl-letf (((symbol-function 'kill-new)
                 (lambda (url &rest _) (setq copied url)))
                ((symbol-function 'message)
                 (lambda (format-string &rest args)
                   (push (apply #'format format-string args) messages)
                   (push message-log-max logged))))
        (hey-test--point-at-link "external-target")
        (hey-show-link)
        (should (equal (car messages)
                       "Link: https://example.invalid/annual#q=1"))
        (should-not (car logged))
        (hey-copy-link)
        (should (equal copied "https://example.invalid/annual#q=1"))
        (should (equal (car messages) "Copied link destination"))
        (should-not (string-match-p "example.invalid" (car messages)))))))

(defconst hey-test--link-forms
  `(("Read [alpha](https://example.invalid/report%20name.pdf) now."
     "alpha"
     "https://example.invalid/report%20name.pdf")
    ("Read [bravo](https://example.invalid/a%0Ab%0Dc%1Bd) now."
     "bravo"
     "https://example.invalid/a%0Ab%0Dc%1Bd")
    ("Read [charlie](https://example.invalid/a%25b%2Fc%3Fd%23e) now."
     "charlie"
     "https://example.invalid/a%25b%2Fc%3Fd%23e")
    ("Read [delta](<https://example.invalid/a%20b>) now."
     "delta"
     "https://example.invalid/a%20b")
    ("Read [echo](https://example.invalid/a%20b \"Note\") now."
     "echo"
     "https://example.invalid/a%20b")
    ("Read [foxtrot](https://example.invalid/a b) now."
     "foxtrot"
     "https://example.invalid/a")
    ("Read [golf](https://example.invalid/wiki/A_%28b%29) now."
     "golf"
     "https://example.invalid/wiki/A_%28b%29")
    ("Read https://example.invalid/hotel%20name.pdf now."
     "hotel%20name"
     "https://example.invalid/hotel%20name.pdf")
    ("Read <https://example.invalid/india%20name.pdf> now."
     "india%20name"
     "https://example.invalid/india%20name.pdf")
    ("Read [juliet][ref] now.\n\n[ref]: https://example.invalid/kilo%20name.pdf"
     "juliet"
     "https://example.invalid/kilo%20name.pdf")
    ("Read ![lima](https://example.invalid/pic%20a.png) now."
     "lima"
     "https://example.invalid/pic%20a.png")
    ("Read [mike](/topics/901) now."
     "mike"
     "https://app.hey.com/topics/901")
    ("Read [november](<https://example.invalid/a%20b> \"Note\") now."
     "november"
     "https://example.invalid/a%20b")
    ("Read [oscar](https://example.invalid/a%20b\n \"Note\") now."
     "oscar"
     "https://example.invalid/a%20b")
    ("Read [papa\nvictor](https://example.invalid/papa%20name.pdf) now."
     "victor"
     "https://example.invalid/papa%20name.pdf")
    ("Read [quebec](/topics/901\n \"Note\") now."
     "quebec"
     "https://app.hey.com/topics/901")
    ("Read [romeo](https://example.invalid/a%2Fb?x=1&amp;copy;=2&y=3)."
     "romeo"
     "https://example.invalid/a%2Fb?x=1&copy;=2&y=3")
    ("Read [sierra](/topics/901?a=1&amp;amp;b=2&amp;#x41;=3)."
     "sierra"
     "https://app.hey.com/topics/901?a=1&amp;b=2&#x41;=3")
    ("Read https://example.invalid/tango?a=1&amp;b=2 now."
     "b=2"
     "https://example.invalid/tango?a=1&b=2")
    ("Read https://example.invalid/victor?a=1&amp;copy;=2 now."
     "copy;=2"
     "https://example.invalid/victor?a=1&copy;=2")
    ("Read (https://example.invalid/a;b%2Fc?x=1&amp;utm\\_source=mail)."
     "source"
     "https://example.invalid/a;b%2Fc?x=1&utm_source=mail")
    ("Read (https://example.invalid/route\\_(east)?x=1&amp;y=2)."
     "east"
     "https://example.invalid/route_(east)?x=1&y=2")
    ("![Chart.jpg](https://example.invalid/chart%2Fq?a=1&amp;copy;=2) <https://example.invalid/chart%2Fq?a=1&amp;copy;=2>"
     ") <https://example.invalid/chart"
     "https://example.invalid/chart%2Fq?a=1&copy;=2")
    ("Read <https://example.invalid/a,b?q=1&amp;copy;=2>."
     "a,b"
     "https://example.invalid/a,b?q=1&copy;=2")
    ("Read <https://[2001:db8::1]/route?q=1&amp;copy;=2>."
     "db8"
     "https://[2001:db8::1]/route?q=1&copy;=2")
    ("Read [https://example.invalid/whiskey?a=1&amp;copy;=2](https://example.invalid/whiskey?a=1&amp;copy;=2)."
     "whiskey"
     "https://example.invalid/whiskey?a=1&copy;=2"))
  "Body link forms: buffer text, a label to visit, and the destination.")

(ert-deftest hey-ui-thread-link-keeps-the-written-destination ()
  "Report every body link form with its escapes and delimiters intact."
  (dolist (case hey-test--link-forms)
    (pcase-let ((`(,markdown ,label ,destination) case))
      (hey-test-with-thread-body markdown
        (let (copied echoed opened)
          (cl-letf (((symbol-function 'kill-new)
                     (lambda (url &rest _) (setq copied url)))
                    ((symbol-function 'browse-url)
                     (lambda (url &rest _) (setq opened url)))
                    ((symbol-function 'message)
                     (lambda (format-string &rest args)
                       (setq echoed (apply #'format format-string args)))))
            (hey-test--point-at-link label)
            (hey-copy-link)
            (should (equal copied destination))
            (hey-follow-link)
            (should (equal opened destination))
            (hey-show-link)
            (should (equal echoed (concat "Link: " destination)))))))))

(ert-deftest hey-ui-thread-link-preview-preserves-full-destination ()
  "Clip previews without changing copied, opened, or tracked destinations."
  (dolist (suffix '("short" "界界界界界界界界界界界界界界界界界界界界%2F?q=full"))
    (let ((destination (concat "https://example.invalid/" suffix)))
      (hey-test-with-thread-body (format "Read [target](%s)." destination)
        (let ((hey-link-echo-max-width 50)
              copied opened echoed logged)
          (cl-letf (((symbol-function 'hey--minimum-window-width)
                     (lambda () 45))
                    ((symbol-function 'kill-new)
                     (lambda (url &rest _) (setq copied url)))
                    ((symbol-function 'browse-url)
                     (lambda (url &rest _) (setq opened url)))
                    ((symbol-function 'message)
                     (lambda (format-string &rest args)
                       (setq logged message-log-max
                             echoed (apply #'format format-string args)))))
            (hey-test--point-at-link "target")
            (hey-show-link)
            (should-not logged)
            (should (<= (string-width echoed) 45))
            (if (equal suffix "short")
                (should (equal echoed (concat "Link: " destination)))
              (should (string-suffix-p "…" echoed))
              (should (string-prefix-p (substring echoed 6 -1) destination)))
            (should (equal hey--echoed-url destination))
            (hey-copy-link)
            (should (equal copied destination))
            (hey-follow-link)
            (should (equal opened destination))
            (should (equal hey--echoed-url destination))
            ;; The configured cap also applies in wider windows.
            (setq hey-link-echo-max-width 35)
            (hey-show-link)
            (should (<= (string-width echoed) 35))
            (dolist (width '(1 5 6 7 0 -1))
              (setq hey-link-echo-max-width width)
              (hey-show-link)
              (should (<= (string-width echoed) (max 1 width))))))))))

(ert-deftest hey-ui-thread-link-lookup-preserves-match-data ()
  "Preserve caller match data when resolving or rejecting a body link."
  (dolist (case (append hey-test--link-forms
                       '(("Read [local](file:///tmp/private)." "local" nil)
                         ("Read <file:///tmp/https://example.invalid/q?a=1&amp;b=2>."
                          "example.invalid" nil)
                         ("Read plain text." "plain" nil))))
    (pcase-let ((`(,markdown ,label ,destination) case))
      (hey-test-with-thread-body markdown
        (hey-test--point-at-link label)
        (string-match "\\(sentinel\\)" "sentinel")
        (let* ((before (match-data))
               (url (hey--link-at-point))
               (after (match-data)))
          (should (equal url destination))
          (should (equal before after)))))))

(ert-deftest hey-ui-thread-link-matches-stay-in-the-current-entry ()
  "Search one entry per lookup and resolve references in the accessible thread."
  (with-temp-buffer
    (hey-thread-mode)
    (setq hey--thread
          (make-hey-thread
           :entries
           (list (make-hey-entry :id "1" :body "[plan]: https://first.invalid")
                 (make-hey-entry
                  :id "2" :body
                  "See [two\nlines](/topics/901) or [PLAN][].\n\n[plan]: https://second.invalid")
                 (make-hey-entry :id "3" :body "Another message."))))
    (hey--render-thread)
    (pcase-let ((`(,_ ,start ,end) (hey--entry-starts))
                (matcher (symbol-function 'thing-at-point-looking-at)))
      (cl-letf (((symbol-function 'thing-at-point-looking-at)
                 (lambda (&rest arguments)
                   (should (<= start (point-min) (point-max) end))
                   (apply matcher arguments))))
        (hey-test--point-at-link "two\nlines")
        (should (equal (hey--link-at-point) "https://app.hey.com/topics/901"))
        (hey-test--point-at-link "or [PLAN")
        (should (equal (hey--link-at-point) "https://first.invalid"))
        (narrow-to-region start end)
        (should (equal (hey--link-at-point) "https://second.invalid"))
        (should (= (point-min) start))
        (should (= (point-max) end))))))

(ert-deftest hey-thread-link-tracking-skips-prose-and-keeps-fontified-references ()
  "Skip Markdown's entry scan on prose and retain its fontified link targets."
  (hey-test-with-fake nil
    (hey-test-with-thread-body
        (concat "[r]: https://example.invalid/one\n[s]: https://example.invalid/two"
                "\n\n[one][r][two][s]\nVisit https://example.invalid/current later.")
      (rename-buffer "HEY synthetic link tracking" t)
      (let ((noninteractive nil)) (font-lock-mode 1))
      (font-lock-ensure)
      (let ((lookup (symbol-function 'markdown-link-at-pos)) (calls 0))
        (cl-letf (((symbol-function 'markdown-link-at-pos)
                   (lambda (position) (cl-incf calls) (funcall lookup position))))
          (hey-test--point-at-link "later")
          (should-not (hey--link-at-point))
          (should (zerop calls))
          (hey-test--point-at-link "current")
          (should (equal (hey--link-at-point) "https://example.invalid/current"))
          (goto-char (point-min))
          (search-forward "[two")
          (backward-char 1)
          (let* ((ref (nth 4 (funcall lookup (point))))
                 (url (car (markdown-reference-definition ref))))
            (should url)
            (should (equal (hey--link-at-point) url))))))))

(ert-deftest hey-ui-thread-echo-reports-a-new-link-only ()
  "Show a destination once, stay silent otherwise, and refresh on re-entry."
  (hey-test-with-thread-body
      "Read [external-target](https://example.invalid/annual)."
    (let (messages)
      (cl-letf (((symbol-function 'message)
                 (lambda (format-string &rest args)
                   (push (apply #'format format-string args) messages))))
        (hey-test--point-at-link "Read")
        (should-not messages)
        (hey-test--point-at-link "external-target")
        (hey--track-body-link)
        (should (equal (car messages) "Link: https://example.invalid/annual"))
        (hey--track-body-link)
        (should (= (length messages) 1))
        (hey-test--point-at-link "Read")
        (hey--track-body-link)
        (should (= (length messages) 1))
        (should-not hey--echoed-url)
        (hey-test--point-at-link "external-target")
        (hey--track-body-link)
        (should (= (length messages) 2))))))

(ert-deftest hey-ui-thread-echo-stays-quiet-from-the-minibuffer ()
  "Leave the echo area alone while the minibuffer is active."
  (dolist (active '(minibufferp active-minibuffer-window))
    (hey-test-with-thread-body
        "Read [external-target](https://example.invalid/annual)."
      (let (messages)
        (cl-letf (((symbol-function 'message)
                   (lambda (format-string &rest args)
                     (push (apply #'format format-string args) messages)))
                  ((symbol-function 'minibufferp)
                   (lambda (&optional _) (eq 'minibufferp active)))
                  ((symbol-function 'active-minibuffer-window)
                   (lambda () (eq 'active-minibuffer-window active))))
          (hey-test--point-at-link "external-target")
          (hey--track-body-link)
          (should-not messages)
          (should-not hey--echoed-url))))))

(ert-deftest hey-ui-cancellation-detaches-request-on-error ()
  "Surface cancellation errors without retaining a stale request."
  (with-temp-buffer
    (setq hey--request 'pending)
    (cl-letf (((symbol-function 'hey-cli-cancel-request)
               (lambda (_request) (error "Synthetic cancellation failure"))))
      (should-error (hey--cancel-request))
      (should-not hey--request))))

(ert-deftest hey-ui-cancellation-invalidates-callback-before-delivery ()
  "Keep synchronous cancellation callbacks out of the next refresh."
  (hey-test-with-list
    (let ((renders 0) failure)
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_account _box _page _owner _key _generation _success fail)
                    (setq failure fail)
                    'pending))))
      (hey-refresh)
      (cl-letf (((symbol-function 'hey-cli-cancel-request)
                 (lambda (_request)
                   (funcall failure (make-hey-error :category 'canceled
                                                   :message "Canceled"))))
                ((symbol-function 'hey--render-list)
                 (lambda (&rest _) (cl-incf renders))))
        (hey-refresh))
      (should (= renders 1))
      (should hey--loading)
      (should-not hey--error))))

(ert-deftest hey-ui-refresh-deduplicates-first-page ()
  "Keep one row per identity on initial load and refresh."
  (hey-test-with-list
    (setq hey--operation-overrides
          `((hey-cli-box-view
             . ,(lambda (_account _box _page _owner _key _generation success _failure)
                  (funcall success
                           (hey-test--postings-envelope
                            (list (hey-test--posting 501 901 "First")
                                  (hey-test--posting 501 901 "Duplicate")
                                  (hey-test--posting 502 902 "Second"))))
                  nil))))
    (dotimes (_ 2)
      (hey-refresh)
      (should (equal (mapcar #'hey-posting-subject hey--records)
                     '("First" "Second"))))))

(ert-deftest hey-ui-preamble-faces-do-not-style-message-bodies ()
  "Apply metadata faces only to the generated thread preamble."
  (with-temp-buffer
    (hey-thread-mode)
    (let ((envelope (copy-tree (hey-test--thread-envelope))))
      (setcdr (assoc "body" (car (cdr (assoc "data" envelope))))
              "Subject: body text\nLabels: ordinary prose")
      (setq hey--thread
            (plist-get (hey-model-normalize-thread envelope
                         '(:account-id "101" :topic-id "901" :subject "Subject"))
                       :value)))
    (hey--render-thread)
    (goto-char (point-min))
    (should (memq 'hey-metadata-label-face
                  (ensure-list (get-text-property (point) 'face))))
    (dolist (text '("Subject: body text" "Labels: ordinary prose"))
      (search-forward text)
      (let ((face (get-text-property (- (point) (length text)) 'face)))
        (should-not (if (listp face) (memq 'hey-metadata-label-face face)
                      (eq face 'hey-metadata-label-face)))))))

(defun hey-list-test--load (raw &optional cursor)
  "Render normalized synthetic RAW postings with optional CURSOR."
  (let ((result (hey-model-normalize-postings
                 (hey-test--postings-envelope raw cursor) hey--source)))
    (setq hey--records (plist-get result :value)
          hey--source (plist-get result :source)))
  (hey--render-list))

(ert-deftest hey-ui-list-restores-row-when-selected-posting-disappears ()
  "Preserve the row and column when a refresh replaces the selected posting."
  (hey-test-with-list
    (hey-list-test--load (list (hey-test--posting 1 11 "First")
                              (hey-test--posting 2 12 "Second")) "more")
    (hey--last-row)
    (should (equal (tabulated-list-get-id) '("101" "2")))
    (move-to-column 8)
    (setq hey--records (hey-test--records-from
                        (hey-test--posting 1 11 "First")
                        (hey-test--posting 3 13 "Replacement")))
    (hey--render-list t)
    (should (equal (tabulated-list-get-id) '("101" "3")))
    (should (= (current-column) 8))
    (hey-previous-row)
    (should (equal (tabulated-list-get-id) '("101" "1")))
    (should-error (hey-previous-row) :type 'user-error)))

(defun hey-list-test--ids ()
  "Return the composite identities of all displayed rows."
  (save-excursion
    (goto-char (point-min))
    (let (ids)
      (while (not (eobp))
        (when-let* ((id (tabulated-list-get-id))) (push id ids))
        (forward-line 1))
      (nreverse ids))))

(ert-deftest hey-list-status-and-failure-preserve-mail-rows ()
  "Leave rows and point intact while changing loading and failure status."
  (hey-test-with-list
    (hey-list-test--load (list (hey-test--posting 1 11 "First")
                              (hey-test--posting 2 12 "Second")) "more")
    (hey-next-row)
    (move-to-column 8)
    (let ((selected (point)) failure)
      (with-silent-modifications
        (put-text-property (line-beginning-position) (line-end-position)
                           'hey-test-row-preserved t))
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_a _s _p _o _k _g _ok bad) (setq failure bad) nil))))
      (cl-letf (((symbol-function 'hey--row-vector)
                 (lambda (&rest _) (ert-fail "Unchanged rows were formatted"))))
        (hey-load-more)
        (should (= (point) selected))
        (should-not (string-match-p "\\[Load more\\]" (buffer-string)))
        (funcall failure (make-hey-error :category 'network :message "Offline"))
        (should (= (point) selected))
        (should (get-text-property (point) 'hey-test-row-preserved))
        (should (string-match-p "Showing stale results" (buffer-string)))
        (should (string-match-p "\\[Load more\\]" (buffer-string)))))))

(ert-deftest hey-list-pagination-formats-only-new-identities ()
  "Append unique rows while preserving prior text, point, counts, and footers."
  (hey-test-with-list
    (hey-list-test--load (list (hey-test--posting 1 11 "First")
                              (hey-test--posting 2 12 "Second")) "more")
    (hey-next-row)
    (let ((selected (point))
          (formatter (symbol-function 'hey--row-vector)) formatted success)
      (with-silent-modifications
        (put-text-property (line-beginning-position) (line-end-position)
                           'hey-test-row-preserved t))
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_a _s _p _o _k _g ok _bad) (setq success ok) nil))))
      (cl-letf (((symbol-function 'hey--row-vector)
                 (lambda (posting now)
                   (push (hey-posting-id posting) formatted)
                   (funcall formatter posting now))))
        (hey-load-more)
        (should-not formatted)
        (funcall success
                 (hey-test--postings-envelope
                  (list (hey-test--posting 2 12 "Duplicate")
                        (hey-test--posting 3 13 "Third")) "last"))
        (should (equal formatted '("3")))
        (should (equal (hey-list-test--ids) '(("101" "1") ("101" "2") ("101" "3"))))
        (should (= (point) selected))
        (should (get-text-property (point) 'hey-test-row-preserved))
        (should (string-match-p "3/3" (hey--status-header)))
        (setq formatted nil)
        (hey-load-more)
        (funcall success (hey-test--postings-envelope nil))
        (should-not formatted)
        (should (= (length (hey-list-test--ids)) 3))
        (should-not (string-match-p "\\[Load more\\]" (buffer-string)))))))

(ert-deftest hey-list-append-rebuilds-when-membership-columns-appear ()
  "Fall back to a full render when a new page changes the visible columns."
  (hey-test-with-list
    (cl-letf (((symbol-function 'hey--minimum-window-width) (lambda () 130)))
      (hey-list-test--load '((("id" . 1) ("topic_id" . 11) ("name" . "First"))) "more")
      (should-not (cl-find "Labels / collections" tabulated-list-format
                           :key #'car :test #'equal))
      (let (success)
        (setq hey--operation-overrides
              `((hey-cli-box-view
                 . ,(lambda (_a _s _p _o _k _g ok _bad) (setq success ok) nil))))
        (hey-load-more)
        (funcall success (hey-test--postings-envelope
                          (list (hey-test--posting 2 12 "With labels")))))
      (should (cl-find "Labels / collections" tabulated-list-format
                       :key #'car :test #'equal))
      (should (equal (hey-list-test--ids) '(("101" "1") ("101" "2"))))
      (dolist (id (hey-list-test--ids))
        (goto-char (point-min))
        (while (not (equal (tabulated-list-get-id) id)) (forward-line 1))
        (should (= (length (tabulated-list-get-entry)) 4))))))

(ert-deftest hey-list-date-cells-survive-resize-and-seen-changes ()
  "Reuse dates across layout changes while updating read-state presentation."
  (hey-test-with-list
    (let ((formatter (symbol-function 'hey-model-format-posting-timestamp))
          (calls 0))
      (cl-letf (((symbol-function 'hey-model-format-posting-timestamp)
                 (lambda (stamp now) (cl-incf calls) (funcall formatter stamp now))))
        (hey-list-test--load (list (hey-test--posting 1 11 "First")
                                  (hey-test--posting 2 12 "Second")))
        (should (= calls 1))
        (hey--resize-buffer 130)
        (hey--resize-buffer 40)
        (setf (hey-posting-seen (car hey--records)) 'seen)
        (hey--redraw-postings (list (car hey--records)))
        (should (= calls 1))
        (should (string-match-p "1/2" (hey--status-header)))
        (hey--first-row)
        (should-not (string-prefix-p "●" (aref (tabulated-list-get-entry) 0)))
        (setf (hey-posting-timestamp (car hey--records)) "2026-09-04T10:00:00")
        (hey--redraw-postings (list (car hey--records)))
        (should (= calls 2))))))

(ert-deftest hey-list-date-cache-invalidates-on-context-and-refresh ()
  "Recompute dates after day, time zone, locale, source, and refresh changes."
  (hey-test-with-list
    (let ((now (encode-time 0 0 12 3 9 2026))
          (process-environment (copy-sequence process-environment))
          (system-time-locale "C")
          (formatter (symbol-function 'hey-model-format-posting-timestamp))
          (calls 0))
      (cl-letf (((symbol-function 'current-time) (lambda () now))
                ((symbol-function 'hey-model-format-posting-timestamp)
                 (lambda (stamp instant)
                   (cl-incf calls) (funcall formatter stamp instant))))
        (hey-list-test--load (list (hey-test--posting 1 11 "First")))
        (should (= calls 1))
        (setq now (time-add now (days-to-time 1)))
        (hey--update-list-status)
        (should (= calls 2))
        ;; Change the cache input without changing Emacs's process-wide zone.
        (push "TZ=UTC0" process-environment)
        (hey--render-list t)
        (should (= calls 3))
        (setq system-time-locale "POSIX")
        (hey--render-list t)
        (should (= calls 4))
        (setq hey--source (hey-test--source 'box "feed" "Feed"))
        (hey--render-list t)
        (should (= calls 5))
        (setq hey--operation-overrides
              `((hey-cli-box-view
                 . ,(lambda (_a _s _p _o _k _g ok _bad)
                      (funcall ok (hey-test--postings-envelope
                                   (list (hey-test--posting 2 12 "Replacement"))))))))
        (hey-refresh)
        (should (= calls 6))
        (should (= (hash-table-count hey--date-cache) 1))))))

(ert-deftest hey-list-refresh-replaces-indexed-posting-and-memberships ()
  "Keep the old posting during a refresh and use the new one after it finishes."
  (hey-test-with-list
    (let (success)
      (setq hey--operation-overrides
            `((hey-cli-box-view
               . ,(lambda (_a _s _p _o _k _g ok _bad) (setq success ok) nil))))
      (cl-letf (((symbol-function 'hey--minimum-window-width) (lambda () 130)))
        (hey-list-test--load (list (hey-test--posting 1 11 "Before")))
        (should (assq 'memberships hey--columns))
        (hey-refresh)
        (should (equal (hey-posting-subject (hey--posting-at-point)) "Before"))
        (funcall success
                 (hey-test--postings-envelope
                  '((("id" . 1) ("topic_id" . 11) ("name" . "After")))))
        (should (equal (tabulated-list-get-id) '("101" "1")))
        (should (equal (hey-posting-subject (hey--posting-at-point)) "After"))
        (should-not (assq 'memberships hey--columns))))))

(ert-deftest hey-list-status-recovers-after-an-external-table-reprint ()
  "Detect a displaced footer marker before changing an externally printed table."
  (hey-test-with-list
    (hey-list-test--load (list (hey-test--posting 1 11 "First")) "more")
    (tabulated-list-print t)
    (setq hey--loading t)
    (hey--update-list-status)
    (should (equal (hey-list-test--ids) '(("101" "1"))))
    (should-not (string-match-p "\\[Load more\\]" (buffer-string)))))

(ert-deftest hey-list-append-matches-a-full-render-after-rows-change ()
  "Keep incremental output identical to a full render across layouts and dates."
  (dolist (width '(40 70 100 140))
    (hey-test-with-list
      (cl-letf (((symbol-function 'hey--minimum-window-width) (lambda () width)))
        (hey-list-test--load
         '((("id" . 1) ("topic_id" . 11) ("name" . "Old")
            ("created_at" . "1999-09-03T10:00:00"))) "more")
        (let (success)
          (setq hey--operation-overrides
                `((hey-cli-box-view
                   . ,(lambda (_a _s _p _o _k _g ok _bad) (setq success ok) nil))))
          (hey-load-more)
          ;; The acknowledged read state changes while the next page is pending.
          (setf (hey-posting-seen (car hey--records)) 'seen)
          (hey--redraw-postings (list (car hey--records)))
          (funcall success
                   (hey-test--postings-envelope
                    '((("id" . 2) ("topic_id" . 12) ("name" . "New")
                       ("created_at" . "2026-09-03T10:00:00"))) "later")))
        (let ((incremental (buffer-substring-no-properties (point-min) (point-max))))
          (hey--render-list t)
          (should (equal incremental
                         (buffer-substring-no-properties (point-min) (point-max)))))))))

; Run time zone mutation only in the fresh batch suite, where TZ restores it.
(ert-deftest hey-list-date-cache-invalidates-when-current-zone-name-is-unchanged ()
  "Reformat historical dates after a timezone rule change with the same offset."
  (skip-unless noninteractive)
  (let ((original-zone (getenv "TZ"))
        (system-time-locale "C")
        (now (encode-time 0 0 12 4 1 2026 t))
        (stamp "2025-07-01T23:30:00Z"))
    (unwind-protect
        (with-temp-buffer
          (hey-list-mode)
          (setq hey--source (make-hey-source :key '(box "101" "imbox")))
          (set-time-zone-rule "GMT0BST,M3.5.0/1,M10.5.0")
          (hey--prepare-date-cache now)
          (let ((hey--render-date-cache hey--date-cache))
            (should (equal (hey--list-date stamp now) "Jul 2, 2025")))
          (let ((old-context (format-time-string "%Y-%m-%d %Z %z" now))
                (old-environment (getenv "TZ")))
            (set-time-zone-rule "GMT0")
            ;; The previous cache key cannot distinguish these rule changes.
            (should (equal old-context (format-time-string "%Y-%m-%d %Z %z" now)))
            (should (equal old-environment (getenv "TZ"))))
          (should (hey--prepare-date-cache now))
          (let ((hey--render-date-cache hey--date-cache))
            (should (equal (hey--list-date stamp now) "Jul 1, 2025"))
            (should (equal-including-properties
                     (hey--list-date stamp now)
                     (hey-model-format-posting-timestamp stamp now)))))
      (set-time-zone-rule original-zone))))

(provide 'hey-test)
;;; hey-test.el ends here
