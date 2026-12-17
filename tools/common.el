;;; common.el --- Shared isolated build helpers -*- lexical-binding: t -*-

;;; Commentary:

;; Common path and dependency setup for repository-local build commands.

;;; Code:

(require 'package)
(require 'subr-x)

(defconst hey-build-root
  (file-name-directory
   (directory-file-name
    (file-name-directory (or load-file-name buffer-file-name))))
  "Absolute repository root used by build scripts.")

(defun hey-build-path (&rest parts)
  "Return a path below the repository root assembled from PARTS."
  (let ((path hey-build-root))
    (dolist (part parts path)
      (setq path (expand-file-name part path)))))

(defun hey-build-environment-directory (name &optional required)
  "Return local directory named by environment variable NAME.
When REQUIRED is non-nil, signal an error if NAME is unset."
  (let ((value (getenv name)))
    (cond
     ((and value (not (string-empty-p value)))
      (let ((directory (file-truename (expand-file-name value))))
        (unless (file-directory-p directory)
          (error "%s does not name a directory: %s" name value))
        (when (file-remote-p directory)
          (error "%s must be local: %s" name value))
        directory))
     (required
      (error "%s must be set" name)))))

(defun hey-build-initialize-packages ()
  "Initialize isolated dependencies."
  (setq package-enable-at-startup nil
        package-user-dir
        (expand-file-name
         (or (getenv "HEY_ELPA_DIR")
             (hey-build-path "test/tmp/elpa"))))
  (package-initialize)
  (when-let* ((markdown-directory
               (hey-build-environment-directory "MARKDOWN_MODE_DIR")))
    (add-to-list 'load-path markdown-directory))
  (unless (locate-library "markdown-mode")
    (error "markdown-mode is unavailable; run make bootstrap")))

(defun hey-build-runtime-files ()
  "Return the ordered explicit runtime package file allowlist."
  '("hey.el" "hey-cli.el" "hey-model.el" "LICENSE"))

(defun hey-build-library-files ()
  "Return the ordered Emacs Lisp library file list."
  '("hey-model.el" "hey-cli.el" "hey.el"))

(defun hey-build-file-sha256 (file)
  "Return the SHA-256 digest of FILE contents."
  (with-temp-buffer
    (set-buffer-multibyte nil)
    (insert-file-contents-literally file)
    (secure-hash 'sha256 (current-buffer))))

(defun hey-build-verify-file (file digest &optional url)
  "Verify local FILE against DIGEST, fetching from URL only when missing."
  (when (file-remote-p file)
    (error "Build dependency must be local: %s" file))
  (if (file-readable-p file)
      (unless (equal (hey-build-file-sha256 file) digest)
        (error "Build dependency failed its SHA-256 check: %s" file))
    (unless url (error "Missing build dependency: %s" file))
    (make-directory (file-name-directory file) t)
    (let ((temp (make-temp-file (concat file "-"))))
      (unwind-protect
          (progn
            (message "Downloading %s" url)
            (url-copy-file url temp t)
            (unless (equal (hey-build-file-sha256 temp) digest)
              (error "Download failed its SHA-256 check: %s" url))
            (rename-file temp file))
        (when (file-exists-p temp) (delete-file temp))))))

(defconst hey-build-lint-sources
  '(("purcell/package-lint" "1865be780a16098f972fef50a52b21ca6ee04df9"
     ("package-lint.el" "36b039a97d69ae251fc69244d7ad13063c43cfcc2cd0a47c60b8e9702991872b")
     ("data/compat-symbols" "69a3afd1c79a47624c6339b6e84962030f141e4fec4bb2e018a497b499757158")
     ("data/stdlib-changes" "ca1ef7f0149ebcfedeeb4ecfa5a9923ca407d3a1e1a922ae0ba6f9b3e8cdf139"))
    ("riscy/melpazoid" "fa703cf506963e59cc99c27f50718488aab0ecaa"
     ("melpazoid/melpazoid.el" "d30a98f10a88ecb9c13110c90233bfac1f28fd44ac7fb60b0536aeb73005d070")))
  "Pin each GitHub repository to a commit and (path SHA-256) pairs.")

(defun hey-build-lint-directory (&optional download)
  "Return the verified lint directory, fetching missing files with DOWNLOAD.
An explicit HEY_LINT_DIR always uses local files only."
  (let* ((local (hey-build-environment-directory "HEY_LINT_DIR"))
         (root (or local (hey-build-path "test/tmp/downloads/lint"))))
    (pcase-dolist (`(,repo ,commit . ,files) hey-build-lint-sources)
      (pcase-dolist (`(,path ,digest) files)
        (hey-build-verify-file
         (expand-file-name path root) digest
         (when (and download (not local))
           (format "https://raw.githubusercontent.com/%s/%s/%s"
                   repo commit path)))))
    root))

(provide 'hey-build-common)
;;; common.el ends here
