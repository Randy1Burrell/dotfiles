;;; early-init.el --- Settings applied before package and GUI startup -*- lexical-binding: t -*-
;;; Commentary:
;;; Code:

;; Only suppress GC before packages load.  The startup and steady-state
;; thresholds are restored by `init-local' on `emacs-startup-hook', which is
;; the single source of truth for GC tuning across bootstraps.
(setq package-enable-at-startup nil
      frame-inhibit-implied-resize t
      gc-cons-threshold most-positive-fixnum
      gc-cons-percentage 0.6)

(provide 'early-init)
;;; early-init.el ends here
