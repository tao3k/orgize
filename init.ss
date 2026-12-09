;;; Org capabilities share Yuanxu's selected source graph.
(import (only-in :tao3k/yuanxu/lang yuanxu!))
(yuanxu!
  :load-modules "./languages/org/modules" mode: explicit mount: Org
  (org-parser) (org-elements) (org-edit) (org-contract))
