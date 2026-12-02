;;; -*- Gerbil -*-
;;; Private native boundary projection; parsing remains the POO strategy's job.
(import (only-in :orgize-fold/parse-org-compiled-product parse-org-compiled-product)
        (only-in :orgize/languages/org/modules/org-elements/fold-product org-fold-product)
        (only-in :orgize/languages/org/modules/org-parser/runtime-parameters native-parameter-overrides)
        (only-in :std/vector/u8vector little u8vector-uint-ref u8vector-uint-set!)
        (only-in :orgize/languages/org/modules/org-parser/macro-funs
                 expand-org-macro-template expand-org-property-macros)
        (only-in :orgize/languages/org/modules/org-parser/block-line-funs org-block-line-facts org-block-document-plan org-dynamic-content-facts)
        (only-in :orgize/languages/org/modules/org-parser/keyword-funs org-keyword-facts)
        (only-in :orgize/languages/org/modules/org-parser/dir-path-funs org-dir-command-plan org-dir-environment-plan)
        (only-in :orgize/languages/org/modules/org-parser/text-funs org-trim)
        (only-in :orgize/languages/org/modules/org-parser/family-funs org-family-call org-document-batch org-link-batch org-affiliation-batch org-logbook-batch org-table-batch)
        (only-in :orgize/languages/org/modules/org-elements/radio-match org-radio-matches)
        (only-in :orgize/languages/org/modules/org-parser/value-funs org-value-plan)
        (only-in :orgize/languages/org/modules/org-parser/runtime-statistics
                 runtime-statistics-snapshot runtime-statistics-delta)
        (only-in :orgize/languages/org/modules/org-contract/parser parse-org-contract-expression)
        (only-in :orgize/languages/org/modules/org-contract/contract-normalize contract-events->rows)
        (only-in :orgize/languages/org/modules/org-contract/document-plan org-contract-document-plan)
        (only-in :orgize/languages/org/modules/org-contract/expectation-parser parse-org-expectation)
        (only-in :gerbil-parser/execution/artifact
                 parse-artifact-success? parse-artifact-events
                 event-kind event-start event-end token-event-token-kind token-event-lexeme)
        (for-syntax
         (only-in :gerbil-parser/language-support/grammar
                 language-grammar-ir language-grammar-machine)
        (only-in :gerbil-parser/execution/artifact parser-machine-grammar-digest)
        (only-in :orgize/languages/org/modules/org-parser/grammar org-mode-language-grammar)
        (only-in :orgize/languages/org/modules/org-contract/grammar org-contract-language-grammar)
        (only-in :orgize/languages/org/modules/org-contract/expectation-grammar org-expectation-language-grammar)))
(export org-events->tape org-request->tape org-event-tape-header
        expression-value-rows expectation-value-rows contract-value-rows)

;; Bounded compile-time projection of the existing grammar, never a second
;; catalog. LR construction and Rust IR generation stay outside native runtime.
(defsyntax (define-org-tape-catalog stx)
  (syntax-case stx ()
    ((_ grammar header indices terminals)
     (let* ((descriptor (case (syntax->datum #'grammar)
                          ((org-mode-language-grammar) org-mode-language-grammar)
                          ((org-contract-language-grammar) org-contract-language-grammar)
                          ((org-expectation-language-grammar) org-expectation-language-grammar)
                          (else (error "unknown tape grammar"))))
            (ir (language-grammar-ir descriptor))
            (digest (parser-machine-grammar-digest
                     (language-grammar-machine descriptor)))
            (rows (let loop ((kinds (cdr (assq 'syntax-kinds
                                              ir)))
                             (index 0))
                    (if (null? kinds) '()
                      (cons (list (caar kinds) index (cadar kinds))
                            (loop (cdr kinds) (+ index 1)))))))
       (with-syntax ((text (datum->syntax #'header (string-append "OEV1" digest)))
                     (catalog (datum->syntax #'indices rows))
                     (terminal-catalog (datum->syntax #'terminals (cdr (assq 'terminals ir)))))
         #'(begin
             (def header (string->utf8 text))
             (def indices
               (let (table (make-hash-table-eq))
                 (for-each (lambda (row)
                             (hash-put! table (car row) (cons (cadr row) (caddr row))))
                           'catalog)
                 table))
             (def terminals 'terminal-catalog)))))))

(define-org-tape-catalog org-mode-language-grammar
  org-event-tape-header org-event-kind-indices org-event-terminals)
(define-org-tape-catalog org-contract-language-grammar
  expression-event-tape-header expression-event-kind-indices expression-event-terminals)
(define-org-tape-catalog org-expectation-language-grammar
  expectation-event-tape-header expectation-event-kind-indices expectation-event-terminals)

(def (put-unsigned! (bytes : :u8vector) (offset : :fixnum) width value)
  (def limit
    (case width
      ((2) #x10000)
      ((4) #x100000000)
      ((8) #x10000000000000000)
      (else (error "invalid Org tape integer width" width))))
  (unless (and (exact-integer? value) (<= 0 value) (< value limit))
    (error "Org tape integer out of range" value width))
  ;; Generic official byte access supports unaligned wire fields. Keep the
  ;; value admission above: the standard writer itself truncates large values.
  (u8vector-uint-set! bytes offset value little width))

;; Linear flattening with core folds; no optional SRFI runtime dependency.
(def (append-map (project : :procedure) (rows : :list))
  (reverse (foldl (lambda (row out) (foldl cons out (project row))) '() rows)))

(def (org-events->tape (events : :list))
  (events->tape events org-event-tape-header org-event-kind-indices))

(def (events->tape (events : :list) (header : :u8vector) (indices :~ hash-table?))
  (let* ((header-size (u8vector-length header))
         (size (foldl (lambda (event total)
                        (+ total (case (car event)
                                   ((start) 3) ((token) 19) ((finish) 1)
                                   (else (error "invalid Org tape event" event)))))
                      header-size events))
         (bytes (make-u8vector size 0)))
    (u8vector-copy! bytes 0 header)
    (let loop ((rest events) (offset header-size))
      (unless (null? rest)
        (let* ((event (car rest))
               (tag (car event))
               (width (case tag ((start) 3) ((token) 19) (else 1))))
          (unless (eq? tag 'finish)
            (let (kind (hash-get indices (cadr event)))
              (unless (and kind (eq? (cdr kind) (if (eq? tag 'start) 'node 'token)))
                (error "invalid Org tape kind" event))
              (u8vector-set! bytes offset (if (eq? tag 'start) 1 2))
              (put-unsigned! bytes (+ offset 1) 2 (car kind))))
          (when (eq? tag 'token)
            (put-unsigned! bytes (+ offset 3) 8 (caddr event))
            (put-unsigned! bytes (+ offset 11) 8 (cadddr event)))
          (loop (cdr rest) (+ offset width)))))
    bytes))

;; Versioned call-scoped request: ONR1, operation, u64 level, u8 policy, UTF-8.
;; Operation 5: OPR2 + Fold wall ns + document product wall ns
;; + Fold thread CPU ns + product thread CPU ns + ODV1.
;; Its clock calls and envelope never execute for ordinary requests.
(def (document-product (source : :u8vector) (overrides : :list) (todo-profile : :t := #f))
  (org-fold-product (parse-org-compiled-product source overrides) source todo-profile))

(def (profile-org-tape (source : :u8vector) (overrides : :list)
                       (monotonic-ns : :procedure) (thread-cpu-ns : :procedure)
                       (todo-profile : :t := #f))
  (let* ((begin (monotonic-ns))
         (cpu-begin (thread-cpu-ns))
         (product (parse-org-compiled-product source overrides))
         (fold-end (monotonic-ns))
         (fold-cpu-end (thread-cpu-ns))
         (tape (org-fold-product product source todo-profile))
         (tape-end (monotonic-ns))
         (cpu-end (thread-cpu-ns)))
    (unless (and (> begin 0) (<= begin fold-end tape-end)
                 (> cpu-begin 0) (<= cpu-begin fold-cpu-end cpu-end))
      (error "native diagnostic monotonic clock failed"))
    (let (bytes (make-u8vector (+ 36 (u8vector-length tape)) 0))
      (u8vector-copy! bytes 0 (u8vector 79 80 82 50))
      (put-unsigned! bytes 4 8 (- fold-end begin))
      (put-unsigned! bytes 12 8 (- tape-end fold-end))
      (put-unsigned! bytes 20 8 (- fold-cpu-end cpu-begin))
      (put-unsigned! bytes 28 8 (- cpu-end fold-cpu-end))
      (u8vector-copy! bytes 36 tape)
      bytes)))

(def (read-unsigned (bytes : :u8vector) (offset : :fixnum) (width : :fixnum))
  (u8vector-uint-ref bytes offset little width))

;; Ledger shares one TODO configuration across all document frames.
(def (read-ledger-profile (request : :u8vector))
  (let (limit (u8vector-length request))
    (def (words (offset : :fixnum))
      (unless (<= (+ offset 4) limit) (error "truncated Ledger TODO profile"))
      (let (count (read-unsigned request offset 4))
        (let loop ((left count) (offset (+ offset 4)) (words '()))
          (if (= left 0) (values (reverse! words) offset)
            (begin
              (unless (<= (+ offset 4) limit) (error "truncated Ledger TODO word"))
              (let* ((from (+ offset 4)) (until (+ from (read-unsigned request offset 4))))
                (unless (<= until limit) (error "invalid Ledger TODO word length"))
                (loop (- left 1) until (cons (utf8->string request from until) words))))))))
    (let*-values (((open offset) (words 16)) ((done offset) (words offset)))
      (values (list open done) offset))))

;; One admitted owner request, at most 64 documents / 64KiB source. The
;; lifecycle feature still chooses the owner; this pure loop adds no scheduler.
;; Each row retains its own ODV1/OPR2 identity, result and source-relative offsets.
(def (org-batch-request->tape (request : :u8vector) level policy profile?
                              ledger? (monotonic-ns :? :procedure := #f)
                              (thread-cpu-ns :? :procedure := #f))
  (def end (u8vector-length request))
  (unless (and (>= end 16) (> level 0) (memv policy '(0 1 2)))
    (error "invalid native Org batch header"))
  (let-values (((todo-profile first) (if ledger? (read-ledger-profile request) (values #f 16))))
    (let* ((count (read-unsigned request 14 2))
           (rows
            (begin
              (unless (<= 1 count 64) (error "invalid native Org batch count"))
              ;; Admit the entire framing before invoking any parser.
              (let admit ((index 0) (offset first) (total 0) (ranges '()))
                (if (= index count)
                  (begin
                    (unless (= offset end) (error "trailing native Org batch bytes"))
                    (reverse ranges))
                  (begin
                    (unless (<= (+ offset 4) end) (error "truncated native Org batch length"))
                    (let* ((length (read-unsigned request offset 4))
                           (start (+ offset 4)) (next (+ start length))
                           (size (+ total length)))
                      (unless (and (<= next end) (<= size 65536))
                        (error "invalid native Org batch source size"))
                      (admit (+ index 1) next size (cons (cons start next) ranges))))))))
           (overrides
            (let (options (native-parameter-overrides level policy))
              (if ledger? (cons '(ledger-source-spans . 1) options) options)))
           (outcomes
            (map
             (lambda (range)
               (with-catch
                ;; Parser failures stay indexed; the owner survives the batch.
                (lambda (exception)
                  (cons 1 (string->utf8 "native Org batch document parse failed")))
                (lambda ()
                  (let (source (subu8vector request (car range) (cdr range)))
                    (cons 0 (if profile?
                              (profile-org-tape source overrides monotonic-ns thread-cpu-ns todo-profile)
                              (document-product source overrides todo-profile)))))))
             rows))
           (size (foldl (lambda (row total) (+ total 5 (u8vector-length (cdr row))))
                        6 outcomes))
           (bytes (make-u8vector size 0)))
      (u8vector-copy! bytes 0 (u8vector 79 66 84 49))
      (put-unsigned! bytes 4 2 count)
      (let write ((rest outcomes) (offset 6))
        (unless (null? rest)
          (let* ((row (car rest)) (payload (cdr row)) (length (u8vector-length payload)))
            (u8vector-set! bytes offset (car row))
            (put-unsigned! bytes (+ offset 1) 4 length)
            (u8vector-copy! bytes (+ offset 5) payload)
            (write (cdr rest) (+ offset 5 length)))))
      bytes)))

;; Opt-in operation 7: OBP1 + six u64 counters + unchanged OBT1 payload.
;; Wall/thread clocks enclose batch framing, parsing and OBT1 assembly, not
;; outer diagnostic copying, initial ONR1 admission or Rust/FFI transport.
;; Process CPU/VM GC snapshots bracket a slightly wider interval and allocate.
;; They include other process/VM work; overlapping intervals are not additive
;; exclusive costs. No collection is forced here.
(def (profile-org-batch (request : :u8vector) level policy ledger?
                        (monotonic-ns : :procedure) (thread-cpu-ns : :procedure))
  (let* ((stats-begin (runtime-statistics-snapshot))
         (begin (monotonic-ns))
         (cpu-begin (thread-cpu-ns))
         (tape (org-batch-request->tape request level policy #t ledger? monotonic-ns thread-cpu-ns))
         (cpu-end (thread-cpu-ns))
         (end (monotonic-ns))
         (stats-end (runtime-statistics-snapshot))
         (stats (runtime-statistics-delta stats-begin stats-end)))
    (unless (and (> begin 0) (<= begin end)
                 (> cpu-begin 0) (<= cpu-begin cpu-end))
      (error "native batch diagnostic clock failed"))
    (let (bytes (make-u8vector (+ 52 (u8vector-length tape)) 0))
      (u8vector-copy! bytes 0 (u8vector 79 66 80 49))
      (put-unsigned! bytes 4 8 (- end begin))
      (put-unsigned! bytes 12 8 (- cpu-end cpu-begin))
      (let write ((index 0))
        (when (< index 4)
          (put-unsigned! bytes (+ 20 (* index 8)) 8 (vector-ref stats index))
          (write (+ index 1))))
      (u8vector-copy! bytes 52 tape)
      bytes)))

(def (org-request->tape request (monotonic-ns :? :procedure := #f)
                        (thread-cpu-ns :? :procedure := #f))
  (unless (and (u8vector? request) (>= (u8vector-length request) 14)
               (equal? (subu8vector request 0 4) (u8vector 79 78 82 49)))
    (error "truncated Org native request"))
  (using ((request :- :u8vector))
    (let ((level (let loop ((index 7) (value 0))
                   (if (< index 0) value
                     (loop (- index 1) (+ (* value 256) (u8vector-ref request (+ 5 index)))))))
          (policy (u8vector-ref request 13)))
      (cond
       ((<= 8 (u8vector-ref request 4) 24)
        (unless (and (= level 0) (= policy 0))
          (error "invalid macro request options"))
        (if (memv (u8vector-ref request 4) '(8 9 15))
          (macro-request->tape request) (semantic-request->tape request)))
       ((memv (u8vector-ref request 4) '(6 7 27 28))
        ;; 27/28 project Ledger source spans through the same batch contract.
        (let* ((operation (u8vector-ref request 4))
               (ledger? (memv operation '(27 28))))
          (if (memv operation '(7 28))
            (profile-org-batch request level policy ledger? monotonic-ns thread-cpu-ns)
            (org-batch-request->tape request level policy #f ledger?))))
       (else
        (case (u8vector-ref request 4)
          ((0 5)
           (let ((source (subu8vector request 14 (u8vector-length request)))
                 (overrides (native-parameter-overrides level policy)))
             (if (= (u8vector-ref request 4) 5)
               (profile-org-tape source overrides monotonic-ns thread-cpu-ns)
               (document-product source overrides))))
          ((1 2 3 4)
           (unless (and (= level 0) (= policy 0))
             (error "invalid expression request options"))
           (let (source (utf8->string request 14 (u8vector-length request)))
             (case (u8vector-ref request 4)
               ((1) (expression->tape source))
               ((2) (expression-values->tape source))
               ((3) (expectation-values->tape source))
               ((4) (contract-values->tape source)))))
          (else (error "unknown native parser operation"))))))))

;; Operations 8/9 carry counted UTF-8 fields, not JSON or source expressions.
;; Admit every length and trailing byte before invoking semantic operations.
(def (macro-request-fields (request : :u8vector))
  (let (end (u8vector-length request))
    (unless (>= end 18) (error "truncated native macro field count"))
    (let (count (read-unsigned request 14 4))
      (unless (> count 0) (error "empty native macro request"))
      (let loop ((index 0) (offset 18) (rows '()))
        (if (= index count)
          (begin
            (unless (= offset end) (error "trailing native macro request bytes"))
            (reverse rows))
          (begin
            (unless (<= (+ offset 4) end) (error "truncated native macro field"))
            (let* ((length (read-unsigned request offset 4))
                   (start (+ offset 4)) (next (+ start length)))
              (unless (<= next end) (error "truncated native macro UTF-8"))
              (loop (+ index 1) next (cons (utf8->string request start next) rows)))))))))

(def (macro-request->tape (request : :u8vector))
  (let* ((fields (macro-request-fields request))
         (value
          (case (u8vector-ref request 4)
            ((8) (expand-org-macro-template (car fields) (cdr fields)))
            ((9 15)
             (let pairs ((rest (cdr fields)) (definitions '()))
               (cond ((null? rest)
                      (expand-org-property-macros
                       (if (= (u8vector-ref request 4) 15) (org-trim (car fields)) (car fields))
                       (reverse definitions)))
                     ((null? (cdr rest)) (error "unpaired native macro definition"))
                     (else (pairs (cddr rest) (cons (cons (car rest) (cadr rest)) definitions)))))))))
    (values->tape (list (cons 4 (string->utf8 value))) org-event-tape-header)))

;; Counted fields share the existing identity-bound value tape, never JSON.
;; Semantic owners emit private string rows; the adapter only frames them.
(def (semantic-request->tape (request : :u8vector))
  (when (and (= (u8vector-ref request 4) 24)
             (> (u8vector-length request) (+ 65536 14)))
    (error "document metadata packet exceeds native byte budget"))
  (let* ((fields (macro-request-fields request))
         (operation (u8vector-ref request 4))
         (expected (case operation ((10) 5) (else 1))))
    (unless (cond ((= operation 12) (even? (length fields)))
                  ((<= 16 operation 24) #t)
                  (else (= (length fields) expected)))
      (error "invalid native semantic field count"))
    (let (rows
          (case operation
            ((10)
             (let (width (string->number (list-ref fields 3)))
               (unless (and (exact-integer? width) (<= 0 width)
                            (member (list-ref fields 4) '("true" "false")))
                 (error "invalid native block options"))
               (org-block-line-facts (car fields) (cadr fields) (caddr fields) width
                                     (string=? (list-ref fields 4) "true"))))
            ((11) (list (org-dynamic-content-facts (car fields))))
            ((12)
             (let loop ((rest fields) (index 0) (rows '()))
               (if (null? rest) (append-map identity (reverse rows))
                 (loop (cddr rest) (+ index 1)
                       (cons (cons (list "index" (number->string index))
                                   (org-keyword-facts (car rest) (cadr rest))) rows)))))
            ((13) (org-dir-command-plan (car fields)))
            ((14) (org-dir-environment-plan (car fields)))
            ((16) (org-family-call fields))
            ((17) (org-document-batch fields))
            ((24) (document-metadata-packets fields))
            ((18) (org-link-batch fields))
            ((19) (org-affiliation-batch fields))
            ((20) (org-logbook-batch fields))
            ((21) (org-table-batch fields))
            ((22) (org-radio-matches (car fields) (cdr fields)))
            ((23) (cond
                   ((equal? (car fields) "contract-document-plan")
                    (org-contract-document-plan (cdr fields)
                      expression-value-rows expectation-value-rows contract-value-rows))
                   ((equal? (car fields) "block-document-plan")
                    (org-block-document-plan (cdr fields)))
                   (else (org-value-plan fields))))))
      (values->tape
       (append-map (lambda (row)
                     (append (list (cons 1 #f))
                             (map (lambda (value) (cons 4 (string->utf8 value))) row)
                             (list (cons 2 #f)))) rows)
       org-event-tape-header))))

;; Only project canonical CST events; the grammar owns token identities.
(def (expression->tape (source : :string))
  (let (artifact (parse-org-contract-expression source))
    (unless (parse-artifact-success? artifact)
      (error "invalid Org expression syntax"))
    (let loop ((rest (parse-artifact-events artifact)) (events '()))
      (if (null? rest)
        (events->tape (reverse events)
                      expression-event-tape-header expression-event-kind-indices)
        (let* ((event (car rest))
               (projected
                (case (event-kind event)
                  ((start-node) (list 'start (vector-ref event 2)))
                  ((finish-node) '(finish))
                  ((token)
                   (let (terminal (assq (token-event-token-kind event)
                                        expression-event-terminals))
                     (unless terminal (error "unknown expression terminal" event))
                     (list 'token (cadr terminal) (event-start event) (event-end event))))
                  ((start-field finish-field) #f)
                  (else (error "unknown canonical expression event" event)))))
          (loop (cdr rest) (if projected (cons projected events) events)))))))

;; Escape semantics belong beside the canonical grammar, not to its Rust
;; consumers. The lexer already admitted a complete quoted token.
(def (expression-string-value (raw : :string))
  (let ((end (- (string-length raw) 1)))
    (let loop ((index 1) (chars '()))
      (if (= index end) (list->string (reverse chars))
        (let ((ch (string-ref raw index)))
          (if (char=? ch #\\)
            (let* ((escaped (string-ref raw (+ index 1)))
                   (value (case escaped
                            ((#\n) #\newline) ((#\t) #\tab)
                            (else escaped))))
              (loop (+ index 2) (cons value chars)))
            (loop (+ index 1) (cons ch chars))))))))

(def (values->tape (rows : :list) (header : :u8vector))
  (let* ((header-size (u8vector-length header))
         (size (foldl (lambda (row total)
                        (+ total (if (cdr row) (+ 9 (u8vector-length (cdr row))) 1)))
                      header-size rows))
         (bytes (make-u8vector size 0)))
    (u8vector-copy! bytes 0 header)
    (u8vector-copy! bytes 0 (u8vector 79 88 86 49))
    (let write ((remaining rows) (offset header-size))
      (unless (null? remaining)
        (let* ((row (car remaining)) (tag (car row)) (payload (cdr row)))
          (u8vector-set! bytes offset tag)
          (if payload
            (let ((length (u8vector-length payload)))
              (put-unsigned! bytes (+ offset 1) 8 length)
              (u8vector-copy! bytes (+ offset 9) payload)
              (write (cdr remaining) (+ offset 9 length)))
            (write (cdr remaining) (+ offset 1))))))
    bytes))

(def (expression-values->tape (source : :string))
  (values->tape (expression-value-rows source) expression-event-tape-header))
(def (expression-value-rows (source : :string))
  (let (artifact (parse-org-contract-expression source))
    (unless (parse-artifact-success? artifact)
      (error "invalid Org expression syntax"))
    (let loop ((rest (parse-artifact-events artifact)) (rows '()))
      (if (null? rest)
        (reverse rows)
        (let* ((event (car rest))
               (row (case (event-kind event)
                      ((start-node) (and (eq? (vector-ref event 2) 'ContractList) (cons 1 #f)))
                      ((finish-node) (and (eq? (vector-ref event 2) 'ContractList) (cons 2 #f)))
                      ((token)
                       (case (token-event-token-kind event)
                         ((atom) (cons 3 (string->utf8 (token-event-lexeme event))))
                         ((string) (cons 4 (string->utf8
                                          (expression-string-value (token-event-lexeme event)))))
                         (else #f)))
                      (else #f))))
          (loop (cdr rest) (if row (cons row rows) rows)))))))

(def (expectation-values->tape (source : :string))
  (values->tape (expectation-value-rows source) expectation-event-tape-header))
(def (expectation-value-rows (source : :string))
  (let (artifact (parse-org-expectation source))
    (unless (parse-artifact-success? artifact)
      (error "invalid Org expectation syntax"))
    (let loop ((rest (parse-artifact-events artifact)) (rows '()) (not-end #f))
      (if (null? rest)
        (reverse rows)
        (let* ((event (car rest))
               (row (and (eq? (event-kind event) 'token)
                         (memq (token-event-token-kind event) '(exists not count operator integer))
                         (cons 3 (string->utf8 (token-event-lexeme event))))))
          ;; Contextual lexing can split adjacent literal terminals. "not"
          ;; and "exists" are words and must be separated by a grammar extra.
          (when (and row (eq? (token-event-token-kind event) 'exists)
                     not-end (= not-end (event-start event)))
            (error "expectation words require a separator"))
          (when (and row (eq? (token-event-token-kind event) 'integer)
                     (>= (string->number (token-event-lexeme event)) (expt 2 64)))
            (error "expectation count exceeds native unsigned range"))
          (loop (cdr rest) (if row (cons row rows) rows)
                (if (and row (eq? (token-event-token-kind event) 'not))
                  (event-end event) not-end)))))))

(def (contract-values->tape (source : :string))
  (values->tape (contract-value-rows source) expression-event-tape-header))
(def (contract-value-rows (source : :string))
  (let (artifact (parse-org-contract-expression source))
    (unless (parse-artifact-success? artifact)
      (error "invalid Org contract syntax"))
    (contract-events->rows (parse-artifact-events artifact) expression-string-value)))

;; Bounded framing only: each packet calls the existing document semantic owner.
(def (document-metadata-packets (fields : :list))
  (let (count (and (pair? fields) (string->number (car fields))))
    (unless (and (exact-integer? count) (<= 1 count 64))
      (error "invalid document metadata packet count"))
    ;; Track the unread field count instead of traversing the entire suffix
    ;; again for every packet. Each packet keeps its original framing check.
    (let loop ((remaining count) (rest (cdr fields))
               (available (length (cdr fields))) (out '()))
      (if (= remaining 0)
        (begin
          (unless (null? rest) (error "trailing document metadata packets"))
          (append-map identity (reverse out)))
        (let (size (and (pair? rest) (string->number (car rest))))
          (unless (and (exact-integer? size) (> size 0) (< size available))
            (error "truncated document metadata packet"))
          (let* ((packet (take (cdr rest) size))
                 (rows (with-catch
                        (lambda (exception) (list (list "error" "native document metadata failed")))
                        (lambda ()
                          (let (rows (org-document-batch packet))
                            (cons (list "ok" (number->string (length rows))) rows))))))
            (loop (- remaining 1) (drop (cdr rest) size)
                  (- available size 1) (cons rows out))))))))
