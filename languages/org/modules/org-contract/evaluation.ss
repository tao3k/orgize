;;; -*- Gerbil -*-
;;; Pure Org contract query and assertion algorithms over a typed graph view.

(import (only-in "value-types.ss" org-contract-definition?)
        (only-in :orgize/languages/org/modules/org-elements/value-types
                 org-element-graph-view?)
        (only-in :orgize/languages/org/modules/org-elements/query
                 make-org-element-query-context org-element-select)
        (only-in :orgize/languages/org/modules/org-elements/values
                 org-element-query-target org-element-graph-records org-element-graph-id-of org-element-graph-parent-of org-element-graph-kind-of)
        (only-in "values.ss"
                 make-org-contract-result
                 org-contract-expectation-operator org-contract-expectation-count
                 org-contract-binding-name org-contract-binding-query
                 org-contract-assertion-id org-contract-assertion-bindings
                 org-contract-assertion-query org-contract-assertion-expectation
                 org-contract-definition-assertions
                 org-contract-definition-scope))
(export org-contract-select org-contract-evaluate-assertion
        org-contract-evaluate-definition)

(def (target-ids target scope-id (bindings :~ hash-table?))
  (cond
   ((eq? target 'scope) (list scope-id))
   ((string? target) (or (hash-get bindings target) '()))
   (else '())))

(def (select-with-context query context scope-id (bindings :~ hash-table?))
  (org-element-select
   query context scope-id
   (target-ids (org-element-query-target query) scope-id bindings)))

;; Weak-key eq? cache of immutable graph-view -> query-context & admitted definitions
;; (eliminates rebuilding the graph index & re-checking contracts on every target).
(def %graph-context-cache (make-hash-table-eq weak-keys: #t))
(def %admitted-definitions (make-hash-table-eq weak-keys: #t))

(def (%context-for-graph graph)
  (or (hash-get %graph-context-cache graph)
      (begin
        (unless (org-element-graph-view? graph)
          (error "Org contract evaluation requires an admitted graph view" graph))
        (let (ctx (make-org-element-query-context graph))
          (hash-put! %graph-context-cache graph ctx)
          ctx))))

(def (org-contract-select query graph scope-id (bindings :~ hash-table? := (make-hash-table)))
  (select-with-context query (%context-for-graph graph)
                       scope-id bindings))

(def (expectation-passed? expectation (actual :- :integer)) => :boolean
  (let (count (org-contract-expectation-count expectation))
    (if (case (org-contract-expectation-operator expectation)
          ((at-least) (>= actual count))
          ((exactly) (= actual count))
          ((at-most) (<= actual count))
          (else #f))
      #t #f)))

(def (evaluate-assertion assertion graph context scope-id)
  (let ((bindings (make-hash-table))
        (id-of (org-element-graph-id-of graph)))
    (for-each
     (lambda (binding)
       (let (name (org-contract-binding-name binding))
         (when (hash-get bindings name)
           (error "duplicate Org contract binding" name))
         (hash-put!
          bindings name
          (map id-of
               (select-with-context (org-contract-binding-query binding)
                                    context scope-id bindings)))))
     (org-contract-assertion-bindings assertion))
    (let* ((matches
            (select-with-context (org-contract-assertion-query assertion)
                                 context scope-id bindings))
           (count (length matches)))
      (make-org-contract-result
       (org-contract-assertion-id assertion)
       count
       (expectation-passed? (org-contract-assertion-expectation assertion)
                            count)))))

(def (org-contract-evaluate-assertion assertion graph scope-id)
  (evaluate-assertion assertion graph
                      (%context-for-graph graph) scope-id))

(def (org-contract-evaluate-definition definition graph scope-id)
  (unless (hash-get %admitted-definitions definition)
    (unless (org-contract-definition? definition)
      (error "Org contract evaluation requires admitted POO values"))
    (hash-put! %admitted-definitions definition #t))
  (let ((context (%context-for-graph graph))
        (id-of (org-element-graph-id-of graph))
        (kind-of (org-element-graph-kind-of graph))
        (parent-of (org-element-graph-parent-of graph)))
    (let loop ((rest (org-element-graph-records graph)))
      (cond
       ((null? rest) (error "Org contract scope is absent" scope-id))
       ((equal? (id-of (car rest)) scope-id)
        (unless
         (case (org-contract-definition-scope definition)
           ((document)
            (and (equal? scope-id 0)
                 (not (parent-of (car rest)))
                 (equal? (kind-of (car rest)) "org-data")))
           ((subtree) (equal? (kind-of (car rest)) "headline"))
           (else #f))
         (error "Org contract scope has the wrong Element kind" scope-id)))
       (else (loop (cdr rest)))))
    (map (lambda (assertion)
           (evaluate-assertion assertion graph context scope-id))
         (org-contract-definition-assertions definition))))
