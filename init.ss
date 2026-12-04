;;; Org capabilities and native leaves share Yuanxu's selected source graph.
(import (only-in :tao3k/yuanxu/lang yuanxu!))
(yuanxu!
  :load-modules "./languages/org/modules" mode: explicit mount: Org
  (org-parser) (org-elements) (org-edit) (org-contract)
  :load-modules "./bindings" mode: explicit mount: Native
  (c))
