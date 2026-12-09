;;; -*- Gerbil -*-
;;; Org Element POO queries -> typed Rust AOT pack, independent of Contract.

(import (only-in :gerbil-parser/language-support/rust/syntax
                 rust-struct rust-static rust-array
                 rust-string rust-identifier rust-render)
        (only-in :gerbil-parser/graph-support/projection
                 graph-projection-digest)
        (only-in :orgize/languages/org/modules/org-parser/grammar org-mode-language-grammar)
        (only-in "graph.ss" org-graph-projection)
        (only-in "value-types.ss" org-named-element-query?)
        (only-in "values.ss"
                 org-named-element-query-id org-named-element-query-query
                 org-element-query-node-kind org-element-query-groups
                 org-element-clause-name org-element-clause-value
                 org-element-clause-match
                 org-element-query-relation org-element-query-target))
(export org-element-property-rust-value
        org-element-query-rust-syntax org-element-query-rust-source
        generate-org-element-query-rust-module)

(def (field-match-value value)
  (rust-identifier
   (case value
     ((exact) "OrgElementFieldMatch::Exact")
     ((contains) "OrgElementFieldMatch::Contains")
     (else (error "unsupported Org Element match" value)))))

(def (relation-value value)
  (rust-identifier
   (case value
     ((any) "OrgElementRelation::Any")
     ((at) "OrgElementRelation::At")
     ((child-of) "OrgElementRelation::ChildOf")
     ((descendant-of) "OrgElementRelation::DescendantOf")
     (else (error "unsupported Org Element relation" value)))))

(def (org-element-property-rust-value clause)
  (let (field (org-element-clause-name clause))
    (rust-struct OrgElementPropertyRule
      (name (rust-string field))
      (value (rust-string (org-element-clause-value clause)))
      (matcher (field-match-value (org-element-clause-match clause))))))

(def (query-value named)
  (unless (org-named-element-query? named)
    (error "query AOT requires an admitted POO value" named))
  (let* ((query (org-named-element-query-query named))
         (target (org-element-query-target query)))
    (unless (or (not target) (eq? target 'scope))
      (error "named Element queries cannot use unbound targets" target))
    (rust-struct OrgElementQueryRule
      (id (rust-string (org-named-element-query-id named)))
      (node_kind (rust-string (org-element-query-node-kind query)))
      (groups (rust-array
               (map (lambda (group)
                      (rust-array (map org-element-property-rust-value group)))
                    (org-element-query-groups query))))
      (relation (relation-value (org-element-query-relation query)))
      (target_scope (rust-identifier (if (eq? target 'scope) "true" "false"))))))

(def (distinct-queries? queries) => :boolean
  (if (and (list? queries)
           (let loop ((remaining queries) (seen '()))
             (or (null? remaining)
                 (let (query (car remaining))
                   (and (org-named-element-query? query)
                        (not (member (org-named-element-query-id query) seen))
                        (loop (cdr remaining)
                              (cons (org-named-element-query-id query) seen)))))))
    #t #f))

(def (org-element-query-rust-syntax queries)
  (unless (and (pair? queries) (distinct-queries? queries))
    (error "query AOT requires distinct admitted named queries" queries))
  (using ((queries :- :list))
    (rust-static QUERIES OrgElementQueryPack
      (rust-struct OrgElementQueryPack
        (graph_digest
         (rust-string (graph-projection-digest
                       org-mode-language-grammar org-graph-projection)))
        (rules (rust-array (map query-value queries)))))))

(def (org-element-query-rust-source queries)
  (rust-render (org-element-query-rust-syntax queries)))

(def (generate-org-element-query-rust-module (output-path :- :string) queries)
  (call-with-output-file output-path
    (lambda (port)
      (write-string (org-element-query-rust-source queries) port))))
