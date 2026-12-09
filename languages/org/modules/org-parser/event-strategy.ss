;;; -*- Gerbil -*-
;;; Org-owned, compositional event strategy. POO parser declarations own markers;
;;; the resulting forms execute in Scheme and its native AOT/FFI program.

(import (only-in :gerbil-parser/language-support/grammar
                 source-ascii-ci-pattern-at? source-offset-after source-pattern-end
                 make-source-block-boundary make-source-boundary-parent
                 source-container-boundary-condition line-structure-heading)
        (only-in :gerbil-parser/language-support/grammar
                 line-structure-blocks
                 block-line-block-node block-line-opening block-line-closing
                 block-line-body-line block-line-begin-token
                 block-line-body-token block-line-end-token block-line-header
                 block-line-indent
                 block-header-argument-token block-header-trivia-token)
        (only-in "parser.ss" org-line-structure)
        (only-in "event-paragraph.ss"
                 paragraph-event-initial paragraph-close-form paragraph-finish-form
                 paragraph-line-form paragraph-event-helpers
                 paragraph-open-condition paragraph-span-forms paragraph-blank-forms)
        (only-in "event-headline-tags.ss"
                 event-headline-tags-initial)
        (only-in "event-headline.ss"
                 headline-form open-headline-forms planning-start-condition
                 heading-marker heading-separator
                 keyword-value-event-helper)
        (only-in "event-inlinetask.ss"
                 inlinetask-event-initial inlinetask-start-condition
                 inlinetask-end-condition inlinetask-open-forms
                 inlinetask-end-forms inlinetask-pending-close-form)
        (only-in "event-source-header.ss"
                 event-source-header-helper event-source-header-forms)
        (only-in "event-babel-call.ss" event-babel-call-helper)
        (only-in "event-include.ss" event-include-initial event-include-forms)
        (only-in "event-table.ss"
                 table-event-initial table-close-form table-or-element-form table-content-helper)
        (only-in "event-table-formula.ss" table-formula-event-helpers)
        (only-in "event-macro.ss" macro-event-helpers)
        (only-in "event-tag-vocabulary.ss" tag-vocabulary-event-helper)
        (only-in "event-list.ss"
                 list-event-initial list-close-paragraph list-close-all list-finish-forms list-or-element-form)
        (only-in "event-special-block.ss"
                 special-event-initial special-block-id special-closing
                 special-boundary-query
                 special-open-form special-close-form)
        (only-in "event-latex-environment.ss"
                 latex-environment-initial latex-boundary-query
                 latex-open-form latex-body-form)
        (only-in "values.ss"
                 make-org-event-block make-org-event-helper
                 org-event-block-id org-event-block-rule))
(export org-event-initial org-event-line-forms org-event-finish-forms
        org-event-helpers)

(def (block-by-node (node :- :symbol))
  (or (ormap (lambda (block)
               (and (eq? (block-line-block-node block) node) block))
             (line-structure-blocks org-line-structure))
      (error "missing Org block declaration" node)))

(def property-rule (block-by-node 'OrgPropertyDrawer))
(def property-open (block-line-opening property-rule))
(def property-close (block-line-closing property-rule))

(def (numbered-blocks (names :- :list))
  (let loop ((rest names) (id 1))
    (if (null? rest) '()
      (cons (make-org-event-block id (block-by-node (car rest)))
            (loop (cdr rest) (+ id 1))))))

(def opaque-blocks
  (numbered-blocks
   '(OrgSourceBlock OrgExampleBlock OrgCommentBlock OrgExportBlock)))

(def container-blocks
  (numbered-blocks
   '(OrgDynamicBlock OrgDrawer OrgQuoteBlock OrgVerseBlock OrgCenterBlock)))

(def boundary-heading (line-structure-heading org-line-structure))
(def container-boundaries
  (map (lambda (parent)
         (make-source-boundary-parent
           (org-event-block-id parent)
           (block-line-closing (org-event-block-rule parent))))
       container-blocks))
(def named-container-boundaries
  (append container-boundaries
          (list (make-source-boundary-parent
                  special-block-id special-closing
                  'special-name-start 'special-name-end))))

(def (future-close-condition rule)
  (source-container-boundary-condition
    (make-source-block-boundary rule boundary-heading)
    container-boundaries 'container-frames))
(def (special-future-condition)
  (source-container-boundary-condition
    special-boundary-query named-container-boundaries 'container-frames))
(def (latex-future-condition)
  (source-container-boundary-condition
    latex-boundary-query named-container-boundaries 'container-frames))
(def ascii-letter-bytes
  (map char->integer
       (string->list "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")))
(def ascii-name-bytes
  (append ascii-letter-bytes
          (map char->integer (string->list "0123456789_-"))))

(def close-paragraph paragraph-close-form)

(def comment-marker '(line-skip-horizontal start))
(def comment-next `(line-step ,comment-marker))
(def comment-line?
  `(and (line-byte-equal? ,comment-marker 35)
        (or (line-byte-equal? ,comment-next 32)
            (line-bytes-all-in? ,comment-next (line-content-end) ()))))
(def close-comment
  '(if (state comment-open)
       ((finish-node) (set-bool comment-open (bool #f))) ()))

(def (comment-line-forms)
  '((if (not (state comment-open))
        ((start-node OrgComment) (set-bool comment-open (bool #t))) ())
    (token CommentLine start end)
    (set-bool after-heading (bool #f))))

(def paragraph-form paragraph-line-form)

(def property-indent '(line-skip-horizontal start))
(def property-key-start `(line-step ,property-indent))
(def property-byte-index '(line-index property-byte-index))
(def property-key-end '(state-offset property-key-end))
(def property-value-start '(state-offset property-value-start))
(def property-value-end '(state-offset property-value-end))
(def ledger-property-trivia-start '(state-offset ledger-property-trivia-start))
(def ledger-source-spans? '(uint-positive? (state ledger-source-spans)))

(def (property-delimiter? index)
  (let (next `(line-step ,index))
    `(and (line-byte-equal? ,index 58)
          (or (line-bytes-all-in? ,next (line-content-end) ())
              (line-bytes-any-in? ,next (line-step ,next) (9 32))))))

(def (property-key-scan-form)
  `(for-line-bytes property-byte-index ,property-key-start (line-content-end)
     ((if (and (uint-equal? (state property-key-end) (uint 0))
               ,(property-delimiter? property-byte-index))
          ((set-uint property-key-end (offset ,property-byte-index))) ()))))

(def (property-key-forms)
  `((set-uint property-key-end (offset (line-scan-until ,property-key-start ":")))
    ;; The first colon is usually the delimiter. Internal colons and other
    ;; unusual input retain the complete delimiter search.
    (if (not ,(property-delimiter? property-key-end))
        ((set-uint property-key-end (uint 0)) ,(property-key-scan-form)) ())))

(def (property-line-forms)
  `((if (line-byte-equal? ,property-indent 58)
        ,(property-key-forms) ())
    (if (and (uint-positive? (state property-key-end))
             (offset-less? ,property-key-start ,property-key-end))
        ((set-uint property-value-start
                   (offset (line-skip-horizontal (line-step ,property-key-end))))
         (set-uint property-value-end (offset (line-trim-end-from ,property-value-start)))
         ;; Ledger attaches the bytes between properties to the drawer so
         ;; adjacent trivia can be written as one span.
         (if ,ledger-source-spans?
             ((token PropertyTrivia ,ledger-property-trivia-start ,property-key-start)
              (start-node OrgNodeProperty))
             ((start-node OrgNodeProperty)
              (token PropertyTrivia start ,property-key-start)))
         (token PropertyKey ,property-key-start ,property-key-end)
         (token PropertyTrivia ,property-key-end ,property-value-start)
         ;; Ledger reads nonempty properties as raw values. The empty
         ;; header node preserves an explicitly empty value.
         (if (and (or (not ,ledger-source-spans?)
                      (not (offset-less? ,property-value-start ,property-value-end)))
                  ,(source-ascii-ci-pattern-at? property-key-start "header-args"))
             ((start-node OrgSourceHeaderArgs)
              ,@(event-source-header-forms property-value-start
                                           property-value-end
                                           property-value-end)
              (finish-node))
             ((token PropertyValue ,property-value-start ,property-value-end)))
         (if ,ledger-source-spans?
             ((set-uint ledger-property-trivia-start (offset ,property-value-end)))
             ((token PropertyTrivia ,property-value-end end)))
         (finish-node))
        ((if ,ledger-source-spans?
             ((token PropertyTrivia ,ledger-property-trivia-start start)
              (set-uint ledger-property-trivia-start (offset end))) ())
         (token TextLine start end)))
    (set-uint property-key-end (uint 0))))

(def (property-body-form)
  `(if ,(container-close-condition property-rule)
       ((if ,ledger-source-spans?
            ((token PropertyTrivia ,ledger-property-trivia-start start)) ())
        (token DrawerEndLine start end) (finish-node)
        (set-bool property-drawer-open (bool #f)))
       ,(property-line-forms)))

(def property-open-condition
  `(and ,(source-ascii-ci-pattern-at? property-indent property-open)
        (line-bytes-all-in?
         ,(source-pattern-end property-indent property-open)
         end (9 10 13 32))
        ,(future-close-condition property-rule)))

(def (property-open-form otherwise)
  `(if ,property-open-condition
       (,close-paragraph (start-node OrgPropertyDrawer)
        (token DrawerBeginLine start end)
        (if ,ledger-source-spans?
            ((set-uint ledger-property-trivia-start (offset end))) ())
        (set-bool after-heading (bool #f))
        (set-bool property-drawer-open (bool #t)))
       ,otherwise))

(def (block-header-forms rule)
  (let* ((opening (block-line-opening rule))
         (marker-end (source-pattern-end '(line-skip-horizontal start) opening))
         (begin-token (block-line-begin-token rule))
         (header (block-line-header rule)))
    (if (not header)
      (if (eq? (block-line-block-node rule) 'OrgExampleBlock)
        `((token ,begin-token start ,marker-end)
          ,@(event-source-header-forms marker-end))
        `((token ,begin-token start end)))
      (let ((argument-token (block-header-argument-token header))
            (trivia-token (block-header-trivia-token header))
            (argument-end
             `(line-scan-word
               (line-skip-horizontal ,marker-end))))
        `((token ,begin-token start ,marker-end)
          (if (offset-less? (line-skip-horizontal ,marker-end) (line-content-end))
              ((token ,trivia-token
                      ,marker-end
                      (line-skip-horizontal ,marker-end))
               (token ,argument-token
                      (line-skip-horizontal ,marker-end)
                      ,argument-end)
               ,@(if (eq? (block-line-block-node rule) 'OrgSourceBlock)
                   (event-source-header-forms argument-end)
                   `((token ,trivia-token ,argument-end end))))
              ((token ,trivia-token ,marker-end end))))))))

(def (opaque-open-form block-id otherwise (close-form close-paragraph))
  (let ((id (org-event-block-id block-id))
        (rule (org-event-block-rule block-id)))
    `(if (and ,(container-open-condition rule)
              ,(future-close-condition rule))
         ,(append (list close-form
                        (list 'start-node (block-line-block-node rule)))
                  (block-header-forms rule)
                  (list '(set-bool after-heading (bool #f))
                        `(set-uint active-opaque-block (uint ,id))))
         ,otherwise)))

(def (opaque-open-chain (close-form close-paragraph))
  (let (chain (foldr (lambda (block rest)
                       (list (opaque-open-form block rest close-form)))
                     '() opaque-blocks))
    `((if (line-byte-equal? (line-skip-horizontal start) 35)
          ,chain ()))))

(def (opaque-body-form block-id otherwise)
  (let ((id (org-event-block-id block-id))
        (rule (org-event-block-rule block-id)))
    `(if (uint-equal? (state active-opaque-block) (uint ,id))
         ((if ,(container-close-condition rule)
              ((token ,(block-line-end-token rule) start end)
               (finish-node) (set-uint active-opaque-block (uint 0)))
              ,(if (memq (block-line-block-node rule)
                          '(OrgSourceBlock OrgExampleBlock))
                   `((start-node OrgBlockBodyLine)
                     (if (and (line-byte-equal? start 44)
                              (or (line-byte-equal? (line-step start) 42)
                                  (and (line-byte-equal? (line-step start) 35)
                                       (line-byte-equal? (line-step (line-step start)) 43))))
                         ((token BlockEscape start (line-step start))
                          (token TextLine (line-step start) end))
                         ((token TextLine start end)))
                     (finish-node))
                   `((token ,(block-line-body-token rule) start end)))))
         (,otherwise))))

(def (opaque-body-chain)
  (foldr opaque-body-form '(token TextLine start end) opaque-blocks))

(def container-indent '(line-skip-horizontal start))

(def (container-marker-end rule)
  (source-pattern-end container-indent (block-line-opening rule)))

(def (container-close-condition rule)
  (let ((closing (block-line-closing rule))
        (indent container-indent))
    `(and ,(source-ascii-ci-pattern-at? indent closing)
          (line-bytes-all-in? ,(source-pattern-end indent closing)
                              end (9 10 13 32)))))

(def (named-container-start rule)
  `(line-skip-horizontal ,(container-marker-end rule)))

(def (container-open-condition rule)
  (let ((opening (block-line-opening rule)))
    (cond
     ((eq? (block-line-block-node rule) 'OrgDrawer)
      (let* ((name-start '(line-step (line-skip-horizontal start)))
             (name-end `(line-scan-key ,name-start))
             (after-colon `(line-step ,name-end)))
        `(and (line-byte-equal? ,container-indent 58)
              (not (line-marker-ascii-ci ,property-open))
              (line-bytes-any-in? ,name-start (line-step ,name-start)
                                  ,ascii-letter-bytes)
              (line-byte-equal? ,name-end 58)
              (line-bytes-all-in? ,after-colon end (9 10 13 32)))))
     ((eq? (block-line-block-node rule) 'OrgDynamicBlock)
      (let ((name-start (named-container-start rule))
            (prefix-end (container-marker-end rule)))
        `(and ,(source-ascii-ci-pattern-at? container-indent opening)
              (line-bytes-any-in? ,prefix-end (line-step ,prefix-end) (9 32))
              (line-bytes-any-in? ,name-start (line-step ,name-start)
                                  ,ascii-letter-bytes)
              (line-bytes-all-in? ,name-start (line-scan-word ,name-start)
                                  ,ascii-name-bytes))))
     (else
      (let (prefix-end (container-marker-end rule))
        `(and ,(source-ascii-ci-pattern-at? container-indent opening)
              (or (line-bytes-all-in? ,prefix-end end (9 10 13 32))
                  (line-bytes-any-in? ,prefix-end (line-step ,prefix-end)
                                      (9 32)))))))))

(def (container-header-forms rule)
  (if (eq? (block-line-block-node rule) 'OrgDrawer)
    (let* ((name-start '(line-step (line-skip-horizontal start)))
           (name-end `(line-scan-key ,name-start)))
      `((token ,(block-line-begin-token rule) start ,name-start)
        (token ,(block-header-argument-token (block-line-header rule))
               ,name-start ,name-end)
        (token ,(block-header-trivia-token (block-line-header rule))
               ,name-end end)))
    (if (eq? (block-line-block-node rule) 'OrgDynamicBlock)
      (let* ((prefix-end (container-marker-end rule))
             (name-start (named-container-start rule))
             (name-end `(line-scan-word ,name-start))
             (header (block-line-header rule)))
        `((token ,(block-line-begin-token rule) start ,prefix-end)
          (token ,(block-header-trivia-token header)
                 ,prefix-end ,name-start)
          (token ,(block-header-argument-token header)
                 ,name-start ,name-end)
          ,@(event-source-header-forms name-end)))
      (block-header-forms rule))))

(def (container-open-form block-id otherwise)
  (let ((id (org-event-block-id block-id))
        (rule (org-event-block-rule block-id)))
    `(if (and ,(container-open-condition rule)
              ,(future-close-condition rule))
         ,(append (list close-paragraph
                        (list 'start-node (block-line-block-node rule)))
                  (container-header-forms rule)
                  (list `(push-frame container-frames (uint ,id))
                        '(set-bool after-heading (bool #f))
                        '(set-bool container-opened (bool #t))))
         ,otherwise)))

(def (container-open-chain)
  (let* ((chain (foldr (lambda (block rest)
                         (list (container-open-form block rest)))
                       '() container-blocks))
         (drawer (block-by-node 'OrgDrawer)))
    `((if (or (line-byte-equal? (line-skip-horizontal start) 35)
              (line-byte-equal? (line-skip-horizontal start) 58))
          ((if ,(container-close-condition drawer) () ,chain)) ()))))

(def (container-close-form block-id otherwise)
  (let ((id (org-event-block-id block-id))
        (rule (org-event-block-rule block-id)))
    `(if (and (stack-nonempty? container-frames)
              (uint-equal? (stack-top container-frames) (uint ,id))
              ,(container-close-condition rule))
         (,close-paragraph
          ,@list-close-all
          ,fixed-width-close
          ,table-close-form
          (token ,(block-line-end-token rule) start end)
          (close-frame container-frames 1)
          (set-bool container-closed (bool #t)))
         ,otherwise)))

(def (container-close-chain)
  (let (chain (foldr (lambda (block rest)
                       (list (container-close-form block rest)))
                     '() container-blocks))
    `((if (stack-nonempty? container-frames)
          ,chain ()))))

(def horizontal-rule-start '(line-skip-horizontal start))
(def horizontal-rule-condition
  `(and ,@(let loop ((index 0) (offset horizontal-rule-start))
            (if (= index 5) '()
              (cons `(line-byte-equal? ,offset 45)
                    (loop (+ index 1) `(line-step ,offset)))))
        (line-bytes-all-in? ,(source-offset-after horizontal-rule-start 5)
                            (line-content-end) (9 32 45))))

(def (horizontal-rule-form otherwise)
  `(if ,horizontal-rule-condition
       (,close-paragraph
        (start-node OrgHorizontalRule)
        (token HorizontalRuleLine start end)
        (finish-node)
        (set-bool after-heading (bool #f)))
       ,otherwise))

(def (diary-sexp-form otherwise)
  `(if (line-starts-with "%%(")
       (,close-paragraph
        ,fixed-width-close
        (start-node OrgDiarySexp)
        (token DiarySexpValue start (line-content-end))
        (token DiarySexpTrivia (line-content-end) end)
        (finish-node)
        (set-bool after-heading (bool #f)))
       ,otherwise))

(def fixed-width-marker '(line-skip-horizontal start))
(def fixed-width-content-start `(line-step ,fixed-width-marker))
(def fixed-width-line?
  `(and (line-byte-equal? ,fixed-width-marker 58)
        (or (line-byte-equal? ,fixed-width-content-start 32)
            (line-bytes-all-in? ,fixed-width-content-start
                                (line-content-end) (9 32)))))
(def fixed-width-close
  '(if (state fixed-width-open)
       ((finish-node) (set-bool fixed-width-open (bool #f))) ()))

(def (fixed-width-form otherwise)
  `(if ,fixed-width-line?
       (,close-paragraph
        (if (not (state fixed-width-open))
            ((start-node OrgFixedWidth)
             (set-bool fixed-width-open (bool #t))) ())
        (if (line-byte-equal? ,fixed-width-content-start 32)
            ((token FixedWidthPrefix start
                    (line-step ,fixed-width-content-start))
             (token FixedWidthValue
                    (line-step ,fixed-width-content-start) end))
            ((token FixedWidthPrefix start ,fixed-width-content-start)
             (token FixedWidthValue ,fixed-width-content-start end)))
        (set-bool after-heading (bool #f)))
       (,fixed-width-close ,@otherwise)))

(def (container-or-opaque-form)
  `(,@(container-open-chain)
    (if (state container-opened)
        ((set-bool container-opened (bool #f)))
        (,@(opaque-open-chain)
         (if (uint-positive? (state active-opaque-block))
             () (,(special-open-form close-paragraph
                                     (special-future-condition))
                 (if (state container-opened)
                     ((set-bool container-opened (bool #f)))
                     (,@(latex-open-form close-paragraph
                                         (latex-future-condition)
                                         (headline-form))))))))))

(def (non-table-element-form)
  `(if ,comment-line?
       (,fixed-width-close
        ,close-paragraph
        ,@(comment-line-forms))
       (,close-comment
        ,(diary-sexp-form
          (list (fixed-width-form
                 (list (horizontal-rule-form
                        (list (property-open-form
                               (container-or-opaque-form)))))))))))

(def (org-table-or-element-form)
  (table-or-element-form close-paragraph fixed-width-close
                         (non-table-element-form)))

;; List continuation admits declared opaque Elements before paragraph text.
;; Keep the owning Item open; close its paragraph only after block admission.
;; A malformed opener has no side effects and remains ordinary list text.
(def (list-opaque-element-forms)
  (opaque-open-chain list-close-paragraph))


(def footnote-label-start '(line-prefix-end "[fn:"))
(def footnote-label-end `(line-scan-key ,footnote-label-start))
(def footnote-content-start `(line-step ,footnote-label-end))
(def footnote-definition?
  `(and (uint-equal? (stack-top container-frames) (uint 0))
        (line-starts-with-ascii-ci "[fn:")
        (offset-less? ,footnote-label-start ,footnote-label-end)
        (line-byte-equal? ,footnote-label-end 93)))

(def (footnote-pending-trivia (reset? : :boolean := #t))
  (append
   '((start-node OrgTextLine)
     (token TextLine (state-offset footnote-blank-start)
            (state-offset footnote-blank-end))
     (finish-node))
   (if reset? '((set-bool footnote-blank-pending (bool #f))) '())))

(def (footnote-close-forms (reset-open? : :boolean := #t) (pending-inside? : :boolean := #t))
  `(,close-paragraph
    ,@list-close-all
    ,table-close-form
    ,fixed-width-close
    ,close-comment
    (close-all-frames container-frames 1)
    ,@(if pending-inside?
        `((if (state footnote-blank-pending)
              ,(footnote-pending-trivia) ())) '())
    (finish-node)
    ,@(if reset-open? '((set-bool footnote-open (bool #f))) '())
    ,@(if pending-inside? '()
        `((if (state footnote-blank-pending)
              ,(footnote-pending-trivia) ())))))

(def (footnote-prepare-open-forms)
  `(,close-paragraph
    ,@list-close-all
    ,table-close-form
    ,fixed-width-close
    ,close-comment))

(def (footnote-open-forms)
  `((start-node OrgFootnoteDefinition)
    (token FootnoteDefinitionDelimiter start ,footnote-label-start)
    (token FootnoteDefinitionLabel ,footnote-label-start ,footnote-label-end)
    (token FootnoteDefinitionDelimiter ,footnote-label-end
           ,footnote-content-start)
    (if (line-bytes-all-in? ,footnote-content-start
                            (line-content-end) (9 32))
        ((token FootnoteDefinitionDelimiter ,footnote-content-start end))
        ,(paragraph-span-forms footnote-content-start 'end))
    (set-bool footnote-open (bool #t))
    (set-bool after-heading (bool #f))))

(def (footnote-or-element-forms)
  `((if ,footnote-definition?
        ((if (state footnote-open)
             ,(footnote-close-forms #f)
             ,(footnote-prepare-open-forms))
         ,@(footnote-open-forms)
         (set-bool footnote-line-handled (bool #t)))
        ((if (state footnote-open)
             ((if (line-blank?)
                  ((if (state footnote-blank-pending)
                       ,(footnote-close-forms #t #f)
                       ((set-uint footnote-blank-start (offset start))
                        (set-uint footnote-blank-end (offset end))
                        (set-bool footnote-blank-pending (bool #t))
                        (set-bool footnote-line-handled (bool #t)))))
                  ((if (state footnote-blank-pending)
                       ((if ,paragraph-open-condition
                            (,@(paragraph-blank-forms '(state-offset footnote-blank-end))
                             (set-bool footnote-blank-pending (bool #f)))
                            ,(footnote-pending-trivia))) ()))))
             ())))
    (if (not (state footnote-line-handled))
        ,(list-or-element-form table-close-form fixed-width-close close-paragraph
                               comment-line? comment-line-forms
                               org-table-or-element-form list-opaque-element-forms
                               '(state dispatch-heading-level)) ())
    (set-bool footnote-line-handled (bool #f))))

(def (headline-or-element-form)
  (def level '(state dispatch-heading-level))
  `((set-uint dispatch-heading-level
              (line-marker-level ,heading-marker ,heading-separator))
    (if (and (uint-equal? (stack-top container-frames) (uint 0))
             (uint-positive? ,level))
        ((if (state footnote-open)
             ,(footnote-close-forms)
             (,@list-close-all
              ,table-close-form
              ,fixed-width-close
              ,close-comment))
         (if (and (state inlinetask-open) ,(inlinetask-end-condition level))
             ,(cons close-paragraph (inlinetask-end-forms))
             ((if (and (not (state inlinetask-open))
                       ,(inlinetask-start-condition level))
                  ,(cons close-paragraph (inlinetask-open-forms level))
                  ((if (state inlinetask-open)
                       ,(open-headline-forms 'inlinetask-body-levels level)
                       ,(open-headline-forms 'open-levels level)))))))
        ,(footnote-or-element-forms))))

(def org-event-initial
  (append
   '((inline-script-policy 2) (ledger-source-spans 0) (dispatch-heading-level 0)
    (headline-marker-end 0) (headline-title-start 0) (headline-title-end 0)
    (open-levels (uint-stack)) (active-opaque-block 0)
    (property-drawer-open #f) (property-key-end 0) (after-heading #f)
    (comment-open #f)
    (fixed-width-open #f))
   table-event-initial
   '((planning-value-start 0) (planning-value-end 0)
    (container-frames (uint-stack)) (container-closed #f)
    (container-opened #f))
   list-event-initial
   '((footnote-open #f) (footnote-line-handled #f)
     (footnote-blank-pending #f)
     (footnote-blank-start 0) (footnote-blank-end 0))
   special-event-initial
   latex-environment-initial
   paragraph-event-initial
   event-headline-tags-initial
   inlinetask-event-initial
   '((property-value-start 0) (property-value-end 0)
     (ledger-property-trivia-start 0))))

(def org-event-helpers
  (append paragraph-event-helpers table-formula-event-helpers macro-event-helpers
          (list table-content-helper event-source-header-helper event-babel-call-helper
                keyword-value-event-helper
                tag-vocabulary-event-helper
                (make-org-event-helper
                 'include-value
                 event-include-initial
                 (event-include-forms 'start 'end)))))

(def inlinetask-pending-keep-condition
  `(or (state property-drawer-open)
       (and (state after-heading) ,planning-start-condition)
       ,property-open-condition))

(def org-event-line-forms
  `(,(inlinetask-pending-close-form inlinetask-pending-keep-condition)
    (if (state latex-open)
        (,latex-body-form)
        ((if (uint-positive? (state active-opaque-block))
             (,(opaque-body-chain))
             ((if (state property-drawer-open)
                  (,(property-body-form))
                  ((if (state comment-open)
                       ((if ,comment-line? () (,close-comment))) ())
                   ,(special-close-form close-paragraph list-close-all
                                        fixed-width-close table-close-form)
                   ,@(container-close-chain)
                   (if (state container-closed)
                       ((set-bool container-closed (bool #f)))
                       ,(headline-or-element-form))))))))))

(def org-event-finish-forms
  `((if (state latex-open) ((finish-node)) ())
    (if (uint-positive? (state active-opaque-block)) ((finish-node)) ())
    (if (state property-drawer-open) ((finish-node)) ())
    (if (or (state table-open) (state table-el-open))
        ((finish-node)) ())
    ,@list-finish-forms
    (if (state fixed-width-open) ((finish-node)) ())
    ,paragraph-finish-form
    (if (state comment-open) ((finish-node)) ())
    (close-all-frames container-frames 1)
    (if (state footnote-open)
        ((if (state footnote-blank-pending)
             ,(footnote-pending-trivia #f) ())
         (finish-node)) ())
    (close-all inlinetask-body-levels)
    (if (or (state inlinetask-open) (state inlinetask-pending))
        ((finish-node)) ())
    (close-all open-levels)))
