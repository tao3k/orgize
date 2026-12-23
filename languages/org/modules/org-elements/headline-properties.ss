;;; -*- Gerbil -*-
;;; Org-only headline properties layered onto the existing Element graph.
;;; No second headline node or parser-engine semantics are introduced.

(import (only-in :std/string/misc string-trim)
        (only-in :gerbil-parser/text/strings
                 string-before ascii-ci=?
                 string-after string-first-word
                 string-trim-start
                 string-rest-after-first-word string-last-word
                 string-prefix? string-suffix?
                 string-words string-single-ascii-uppercase?
                 string-unsigned-at-most? string-lowercase)
        (only-in "value-types.ss" org-element-graph-view?)
        (only-in "values.ss"
                 make-org-element-graph-view
                 make-org-headline-properties org-headline-property-field
                 org-element-graph-records org-element-graph-id-of
                 org-element-graph-parent-of org-element-graph-kind-of
                 org-element-graph-field-of))
(export org-element-with-headline-properties
        todo-word-name
        todo-open-words
        todo-done-words
        todo-state-from-directives
        headline-todo-fields
        todo-keyword-from-directives
        headline-content-after-todo
        headline-source-title
        planning-key-kind
        headline-display-title
        headline-anchor-slug
        headline-comment?
        priority-token?
        headline-priority-cookie
        todo-keyword-matches?
        memory-headline-state
        todo-directive?)

(def (split-first (text :- :string))
  (let (size (string-length text))
    (let loop ((index 0))
      (cond
       ((= index size) (cons text ""))
       ((char-whitespace? (string-ref text index))
        (cons (substring text 0 index)
              (string-trim (substring text index size))))
       (else (loop (+ index 1)))))))

(def (split-last (value :- :string))
  (let (size (string-length value))
    (let loop ((index (- size 1)))
      (cond
       ((< index 0) #f)
       ((char-whitespace? (string-ref value index))
        (cons (string-trim (substring value 0 index))
              (string-trim (substring value (+ index 1) size))))
       (else (loop (- index 1)))))))

(def (todo-directive? key) => :boolean
  (if (and (string? key)
           (or (ascii-ci=? key "TODO")
               (ascii-ci=? key "SEQ_TODO")
               (ascii-ci=? key "TYP_TODO")))
    #t #f))

;; A file-local directive's keyword words are an Org-owned algorithm.  The
;; AOT functions return typed vectors, not generated source or a string wire.
(def (todo-word-name (word :- :string))
  (string-before word "("))

(def (todo-open-words (directive :- :string))
  (map todo-word-name
         (string-words (string-before directive "|"))))

(def (todo-done-words (directive :- :string))
  (map todo-word-name
         (string-words (string-after directive "|"))))

(def (todo-word-state (candidate :- :string) (directives :- :list)
                      (configured-todo :- :list) (configured-done :- :list)) => :string
  (if (equal? candidate "") ""
    (if (null? directives)
      (if (ormap (lambda (word) (equal? candidate word)) configured-todo)
        "todo"
        (if (ormap (lambda (word) (equal? candidate word)) configured-done)
          "done" ""))
      (if (ormap
           (lambda (directive)
             (let* ((open-side (string-before directive "|")))
               (ormap
                (lambda (word)
                  (equal? candidate (string-before word "(")))
                (string-words open-side))))
           directives)
        "todo"
        (if (ormap
             (lambda (directive)
               (let* ((done-side (string-after directive "|")))
                 (ormap
                  (lambda (word)
                    (equal? candidate (string-before word "(")))
                  (string-words done-side))))
             directives)
          "done" "")))))

;; File-local keyword Elements override the caller's configured TODO profile.
(def (todo-state-from-directives (title :- :string) (directives :- :list)
                                 (configured-todo :- :list) (configured-done :- :list)) => :string
  (todo-word-state (string-first-word title) directives configured-todo configured-done))

(def (headline-todo-fields (title :- :string) (open :- :list) (done :- :list))
  (let* ((title (string-trim title))
         (parts (split-first title))
         (word (car parts))
         (state (todo-word-state word '() open done)))
    (if (string=? state "")
        (values state "" title)
        (values state word (cdr parts)))))

;; The keyword value is a source-owned string, not a Rust re-parse of title.
(def (todo-keyword-from-directives (title :- :string) (directives :- :list)
                                   (configured-todo :- :list) (configured-done :- :list))
  (if (equal? (todo-state-from-directives
                 title directives configured-todo configured-done) "")
      ""
      (string-first-word title)))

(def (headline-content-after-todo (title :- :string) (directives :- :list)
                                  (configured-todo :- :list) (configured-done :- :list))
  (if (equal? (todo-keyword-from-directives
                 title directives configured-todo configured-done) "")
      (string-trim title)
      (string-rest-after-first-word title)))

;; The source-backed title excludes the tag suffix but retains its preceding
;; whitespace. TODO and priority are admitted by the same Scheme algorithms.
(def (headline-source-title (title-body :- :string) (todo-keyword :- :string))
  (let* ((after-todo
            (if (equal? todo-keyword "") title-body
              (string-trim-start (string-after title-body todo-keyword))))
           (first (string-first-word after-todo)))
      (if (priority-token? first)
        (string-trim-start (string-after after-todo first))
        (string-trim-start after-todo))))

(def (planning-key-kind (key :- :string)) => :string
  (if (ascii-ci=? key "SCHEDULED") "scheduled"
    (if (ascii-ci=? key "DEADLINE") "deadline"
      (if (ascii-ci=? key "CLOSED") "closed" ""))))

(def (priority-token? word) => :boolean
  (if (and (string? word)
           (string-prefix? word "[#")
           (string-suffix? word "]")
           (let* ((after-prefix (string-after word "[#"))
                  (inner (string-before after-prefix "]")))
             (and (equal? (string-after after-prefix "]") "")
                  (or (string-single-ascii-uppercase? inner)
                      (string-unsigned-at-most? inner 64)))))
    #t #f))

;; Return only an admitted cookie's value.  The empty string means that the
;; headline has no priority; the Rust projection never scans title syntax.
(def (headline-priority-cookie (content :- :string))
  (let* ((word (string-first-word content))
           (after-prefix (string-after word "[#")))
      (if (priority-token? word)
        (string-before after-prefix "]")
        "")))

(def (headline-display-title (content :- :string) has-tags)
  (let* ((trimmed (string-trim content))
         (without-priority
          (if (string-prefix? trimmed "[#")
              (let (parts (split-first trimmed))
                (if (priority-token? (car parts)) (cdr parts) trimmed))
              trimmed)))
    (if has-tags
        (let (parts (split-last without-priority))
          (if parts (car parts) ""))
        without-priority)))

(def (headline-anchor-slug (title :- :string))
  (let* ((lower (string-lowercase title)))
    (string-join (string-words lower) "-")))

;; Org's COMMENT marker is a case-sensitive headline word after TODO and
;; priority have been resolved. Structural keywords remain case-insensitive.
(def (headline-comment? display-title) => :boolean
  (if (and (string? display-title)
           (equal? (string-first-word display-title) "COMMENT"))
    #t #f))

;; A query checks the source keyword only after the same Scheme-owned state
;; algorithm admits it under file-local or configured declarations. The call is
;; lowered to Rust with an explicit typed pure-function signature.
(def (todo-keyword-matches? (title :- :string) (directives :- :list)
                            (configured-todo :- :list) (configured-done :- :list)
                            (expected :- :string)) => :boolean
  (let* ((state (todo-state-from-directives
                   title directives configured-todo configured-done))
           (candidate (string-first-word title)))
      (if (and (or (equal? state "todo") (equal? state "done"))
               (equal? candidate expected))
        #t #f)))

;; Memory is a projection of admitted headline, planning and tag Elements.
;; Rust supplies those typed Element facts; this Scheme function owns their
;; lifecycle meaning in both the interpreter and the AOT consumer.
(def (memory-headline-state (todo-type :- :string) closed planned archived) => :string
  (if archived "archived"
    (if (or (equal? todo-type "done") closed) "closed"
      (if (or (equal? todo-type "todo") planned) "current"
        "background"))))

(def (document-todo-directives (records :- :list) (kind-of :- :procedure) (field-of :- :procedure))
  (let loop ((rest records) (directives '()))
    (if (null? rest)
      (reverse directives)
      (let* ((record (car rest))
             (key (and (equal? (kind-of record) "keyword")
                       (field-of record "key")))
             (value (and key (field-of record "value"))))
        (if (and (string? key) (todo-directive? key) (string? value))
          (loop (cdr rest) (cons value directives))
          (loop (cdr rest) directives))))))

(def (tag-char? char) => :boolean
  (if (and (char? char)
           (or (char-alphabetic? char) (char-numeric? char)
               (memv char '(#\_ #\@ #\# #\%))))
    #t #f))

(def (tag-token (word :- :string))
  (let (size (string-length word))
    (and (> size 2)
         (char=? (string-ref word 0) #\:)
         (char=? (string-ref word (- size 1)) #\:)
         (let (tags (string-split (substring word 1 (- size 1)) #\:))
           (and (pair? tags)
                (andmap (lambda (tag)
                          (and (> (string-length tag) 0)
                               (let loop ((index 0))
                                 (or (= index (string-length tag))
                                     (and (tag-char? (string-ref tag index))
                                          (loop (+ index 1)))))))
                        tags)
                tags)))))

(def (decode-headline (title :- :string) (directives :- :list)
                      (configured-todo :- :list) (configured-done :- :list))
  (let* ((state-value (todo-state-from-directives
                       title directives configured-todo configured-done))
         (state (if (equal? state-value "") #f state-value))
         (todo-value (todo-keyword-from-directives
                      title directives configured-todo configured-done))
         (todo (and state (not (equal? todo-value "")) todo-value))
         (after-todo (headline-content-after-todo
                      title directives configured-todo configured-done))
         (next (split-first (string-trim after-todo)))
         (priority-value (headline-priority-cookie after-todo))
         (priority (and (not (equal? priority-value "")) priority-value))
         (after-priority (if priority (cdr next) after-todo))
         (last (or (split-last after-priority)
                   (and (tag-token after-priority)
                        (cons "" after-priority))))
         (tags (and last (tag-token (cdr last)))))
    (make-org-headline-properties
     title (if tags (car last) (string-trim after-priority))
     todo state priority (or tags '()))))

(def (org-element-with-headline-properties
      graph (configured-todo : :list := '("TODO")) (configured-done : :list := '("DONE")))
  (unless (org-element-graph-view? graph)
    (error "headline properties require an admitted Org Element graph" graph))
  (let* ((records (org-element-graph-records graph))
         (id-of (org-element-graph-id-of graph))
         (parent-of (org-element-graph-parent-of graph))
         (kind-of (org-element-graph-kind-of graph))
         (field-of (org-element-graph-field-of graph))
         (directives (document-todo-directives records kind-of field-of))
         (headlines (make-hash-table)))
    (for-each
     (lambda (record)
       (when (member (kind-of record) '("headline" "inlinetask"))
         (let (title (field-of record "title"))
           (when (string? title)
             (hash-put! headlines (id-of record)
                        (decode-headline title directives
                                         configured-todo configured-done))))))
     records)
    (make-org-element-graph-view
     records id-of parent-of kind-of
     (lambda (record name)
       (let (properties (hash-get headlines (id-of record)))
         (if properties
           (let-values (((known? projected)
                         (org-headline-property-field properties name)))
             (if known? projected (field-of record name)))
           (field-of record name)))))))
