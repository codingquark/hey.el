;;; lint.el --- Run checkdoc, package-lint, and melpazoid -*- lexical-binding: t -*-

;;; Commentary:

;; Run strict documentation and package metadata linting.

;;; Code:

(require 'cl-lib)
(require 'checkdoc)
(load (expand-file-name
       "common.el" (file-name-directory (or load-file-name buffer-file-name)))
      nil 'nomessage)

(hey-build-initialize-packages)
(let ((root (hey-build-lint-directory)))
  ;; Load exact source paths even when an older release is installed.
  (load (expand-file-name "package-lint.el" root) nil 'nomessage t)
  ;; The batch entry point scans the working directory and writes .elc files.
  ;; Load only the checks and apply them to our explicit library list below.
  (let ((noninteractive nil))
    (load (expand-file-name "melpazoid/melpazoid.el" root) nil 'nomessage t)))

(setenv "PACKAGE_MAIN" "hey.el")
(add-to-list 'load-path hey-build-root)

(defun hey-build-melpazoid (file)
  "Return melpazoid diagnostics for FILE, including optional style checks."
  (let ((melpazoid--pending "")
        diagnostics)
    (cl-letf (;; The pinned checker uses a fourth argument to `string-match'
              ;; unavailable in Emacs 28.  Preserve match data on all versions.
              ((symbol-function 'melpazoid-flag--exclude-p)
               (lambda (pattern)
                 (and pattern (string-match-p pattern (match-string 0)))))
              ;; Upstream prints reports without setting a failing exit status.
              ((symbol-function 'melpazoid-commit-pending)
               (lambda ()
                 (push melpazoid--pending diagnostics)
                 (melpazoid-discard-pending))))
      (with-current-buffer (find-file-noselect file)
        (melpazoid-section-check-declare file)
        (melpazoid-section-forward-declarations)
        (melpazoid-section-miscellaneous)
        (melpazoid-check-picky)
        (unless (string-empty-p melpazoid--pending)
          (melpazoid-commit-pending))))
    (nreverse diagnostics)))

(defun hey-build-checkdoc-current-buffer ()
  "Check the current buffer and fail batch execution on diagnostics."
  (let ((checkdoc-autofix-flag nil)
        (checkdoc-pending-errors nil))
    ;; `checkdoc-batch' is newer than Emacs 28.2.  Prevent the interactive
    ;; display helper from clearing the diagnostic flag, then turn that flag
    ;; into a batch failure here.
    (cl-letf (((symbol-function 'checkdoc-show-diagnostics) #'ignore))
      (checkdoc-current-buffer t))
    (when checkdoc-pending-errors
      (when-let* ((diagnostics (get-buffer checkdoc-diagnostic-buffer)))
        (with-current-buffer diagnostics
          (princ (buffer-string)))
        (terpri))
      (error "checkdoc reported diagnostics"))))

(dolist (file (hey-build-library-files))
  (when-let* ((diagnostics (get-buffer checkdoc-diagnostic-buffer)))
    (kill-buffer diagnostics))
  (setq checkdoc-pending-errors nil)
  (with-current-buffer (find-file-noselect (hey-build-path file))
    (hey-build-checkdoc-current-buffer)))

(let ((failed nil)
      (main-file (hey-build-path "hey.el")))
  (dolist (file (hey-build-library-files))
    (dolist (report (hey-build-melpazoid (hey-build-path file)))
      (setq failed t)
      (princ report))
    (with-temp-buffer
      (insert-file-contents (hey-build-path file))
      (setq buffer-file-name (hey-build-path file))
      (emacs-lisp-mode)
      (let ((package-lint-main-file main-file))
        (dolist (diagnostic (package-lint-buffer))
          (setq failed t)
          (pcase-let ((`(,line ,column ,type ,message) diagnostic))
            (message "%s:%d:%d: %s: %s"
                     file line column type message))))))
  (when failed
    (error "package-lint or melpazoid reported diagnostics")))

(message "checkdoc, package-lint, and melpazoid completed without diagnostics")
