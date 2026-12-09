;;; -*- Gerbil -*-
;;; Pure Org Element map, property, lineage, and scoped selection.

(import (only-in :clan/poo/object .o .ref)
        (only-in :clan/poo/type element?)
        (only-in :gerbil-parser/graph-support/query
                 make-graph-query-context
                 graph-query-map graph-query-lineage? graph-query-select)
        (only-in "value-types.ss"
                 +org-element-schema+ +org-element-context-kind+
                 OrgElementRow OrgElementId OrgElementKind
                 OrgElementQueryContext org-element-query?
                 org-element-query-clause? org-element-predicate?
                 org-element-graph-view? org-element-query-context?)
        (only-in "values.ss"
                 make-org-element-query-groups org-element-clause-kind
                 make-org-element-predicate
                 org-element-clause-name org-element-clause-value
                 org-element-clause-match
                 org-element-query-node-kind org-element-query-groups
                 org-element-predicate-groups
                 org-element-query-relation
                 org-element-graph-field-of))
(export org-element-query-compose org-element-predicate-all
        org-element-predicate-any
        make-org-element-query-context org-element-map
        org-element-property org-element-lineage? org-element-select
        org-local-path-occurrence?)

;; Literal host-local path detection in a native field. URI path separators,
;; repo-relative paths and ordinary slash punctuation are not rooted paths.
;; Encoded/constructed paths and reference-target existence remain separate.
(def (org-local-path-occurrence? text) => :boolean
  (if (not (string? text))
    #f
    (using ((text :- :string))
      (let (size (string-length text))
        (def (at (i :- :fixnum)) (and (< i size) (string-ref text i)))
        (def (separator? c) => :boolean
          (if (or (not c) (char-whitespace? c)
                  (memv c '(#\[ #\] #\( #\) #\< #\> #\" #\' #\` #\= #\{ #\})))
            #t #f))
        (def (boundary? (i :- :fixnum)) => :boolean
          (if (or (= i 0) (separator? (at (- i 1)))) #t #f))
        (def (path-char? c) => :boolean
          (if (and c (not (separator? c))) #t #f))
        (def (slash? c) => :boolean
          (if (and c (memv c '(#\/ #\\))) #t #f))
        (def (drive-letter? c) => :boolean
          (if (and c (or (char<=? #\a c #\z) (char<=? #\A c #\Z))) #t #f))
        (def (file-prefix? (i :- :fixnum)) => :boolean
          (if (and (<= (+ i 5) size)
                   (string-ci=? (substring text i (+ i 5)) "file:"))
            #t #f))
        (if (let loop ((i 0))
              (and (< i size)
                   (or (and (boundary? i)
                            (or (and (eqv? (at i) #\/) (path-char? (at (+ i 1))))
                                (and (eqv? (at i) #\\) (eqv? (at (+ i 1)) #\\)
                                     (path-char? (at (+ i 2))))
                                (and (drive-letter? (at i)) (eqv? (at (+ i 1)) #\:)
                                     (slash? (at (+ i 2))))
                                (and (eqv? (at i) #\~) (slash? (at (+ i 1))))
                                (and (file-prefix? i)
                                     (or (slash? (at (+ i 5)))
                                         (and (drive-letter? (at (+ i 5)))
                                              (eqv? (at (+ i 6)) #\:)
                                              (slash? (at (+ i 7))))
                                         (and (eqv? (at (+ i 5)) #\~)
                                              (slash? (at (+ i 6))))))))
                       (loop (+ i 1)))))
          #t #f)))))

(def (conjoin-groups (left :- :list) (right :- :list))
  (let (combined
        (apply append
               (map (lambda (group)
                      (map (lambda (other) (append group other)) right))
                    left)))
    (when (or (> (length combined) 32)
              (ormap (lambda (group) (> (length group) 16)) combined))
      (error "Org Element predicate expansion exceeds the AOT bound"))
    combined))

(def (predicate-clause-groups clause)
  (cond
   ((org-element-predicate? clause) (org-element-predicate-groups clause))
   ((and (org-element-query-clause? clause)
         (eq? (org-element-clause-kind clause) 'property))
    (list (list clause)))
   (else (error "Org Element predicate requires POO property clauses" clause))))

(def (org-element-predicate-all clauses)
  (unless (pair? clauses)
    (error "all-of requires at least one Org Element predicate"))
  (using ((clauses :- :list))
    (make-org-element-predicate
     (let loop ((rest clauses) (groups (list '())))
       (if (null? rest) groups
         (loop (cdr rest)
               (conjoin-groups groups
                               (predicate-clause-groups (car rest)))))))))

(def (org-element-predicate-any clauses)
  (unless (pair? clauses)
    (error "any-of requires at least one Org Element predicate"))
  (using ((clauses :- :list))
    (let (groups (apply append (map predicate-clause-groups clauses)))
      (when (> (length groups) 32)
        (error "Org Element predicate alternatives exceed the AOT bound"))
      (make-org-element-predicate groups))))

(def (org-element-query-compose kind (clauses :- :list))
  (let loop ((rest clauses) (groups (list '()))
             (relation 'any) (target #f))
    (if (null? rest)
      (make-org-element-query-groups kind groups relation target)
      (let (clause (car rest))
        (if (and (org-element-query-clause? clause)
                 (eq? (org-element-clause-kind clause) 'relation))
          (begin
           (unless (eq? relation 'any)
             (error "duplicate Org Element relation clause" kind))
           (loop (cdr rest) groups
                 (org-element-clause-name clause)
                 (org-element-clause-value clause)))
          (loop (cdr rest)
                (conjoin-groups groups (predicate-clause-groups clause))
                relation target))))))

;; Weak-key eq? memo of immutable contexts & queries already admitted by their
;; full POO contracts (auto-GC'd; any foreign object still runs full validation).
(def %admitted-contexts (make-hash-table-eq weak-keys: #t))
(def %admitted-queries  (make-hash-table-eq weak-keys: #t))

(def (make-org-element-query-context graph-value)
  (unless (org-element-graph-view? graph-value)
    (error "Org Element query requires an admitted graph view" graph-value))
  (let (value
        (.o kind: +org-element-context-kind+
            schema: +org-element-schema+
            graph: graph-value
            index: (make-graph-query-context OrgElementRow OrgElementId OrgElementKind
                                             graph-value)))
    (unless (element? OrgElementQueryContext value)
      (error "invalid Org Element query context"))
    (hash-put! %admitted-contexts value graph-value)
    value))

(def (context-graph context)
  (or (hash-get %admitted-contexts context)
      (begin
        (unless (org-element-query-context? context)
          (error "Org Element query requires an admitted context" context))
        (let (g (.ref context 'graph))
          (hash-put! %admitted-contexts context g)
          g))))

(def (org-element-property context record (name :- :string))
  ((org-element-graph-field-of (context-graph context)) record name))

(def (org-element-map context (kind :- :string) (predicate :- :procedure))
  (context-graph context)
  (graph-query-map (.ref context 'index) kind predicate))

(def (org-element-lineage? context ancestor descendant) => :boolean
  (context-graph context)
  (if (graph-query-lineage? (.ref context 'index) ancestor descendant)
    #t #f))

(def (%compiled-query-plan query)
  (or (hash-get %admitted-queries query)
      (begin
        (unless (org-element-query? query)
          (error "Org Element select requires an admitted query" query))
        (let (plan (vector
                    (org-element-query-node-kind query)
                    (org-element-query-relation query)
                    (map (lambda (group)
                           (map (lambda (clause)
                                  (vector (org-element-clause-name clause)
                                          (org-element-clause-value clause)
                                          (org-element-clause-match clause)))
                                group))
                         (org-element-query-groups query))))
          (hash-put! %admitted-queries query plan)
          plan))))

(def (org-element-select query context scope-id (targets :- :list))
  (let* ((plan (%compiled-query-plan query))
         (graph (context-graph context))
         (field-of (org-element-graph-field-of graph))
         (node-kind (vector-ref plan 0))
         (relation  (vector-ref plan 1))
         (compiled-groups (vector-ref plan 2)))
    (graph-query-select
     (.ref context 'index)
     node-kind
     scope-id
     relation
     targets
     (lambda (record)
       (ormap
        (lambda (group)
          (andmap
           (lambda (c)
             (let* ((actual (field-of record (vector-ref c 0)))
                    (expected (vector-ref c 1))
                    (matcher (vector-ref c 2))
                    (matches?
                     (lambda (value)
                       (and (string? value)
                            (case matcher
                              ((exact) (equal? value expected))
                              ((contains) (string-contains value expected))
                              ((local-path) (org-local-path-occurrence? value)))))))
               (if (list? actual)
                 (ormap matches? actual)
                 (matches? actual))))
           group))
        compiled-groups)))))
