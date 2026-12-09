;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;; POO contracts for Org-owned structural edits and canonical section specs.

(import (only-in :clan/poo/object .o .ref .cc)
        (only-in :clan/poo/type define-type Type. element? Bool Fun
                 Record String List Pair Enum Exactly Or Nullable)
        (only-in :clan/poo/number UInt)
        (only-in :tao3k/yuanxu/types/contracts YuanxuContract.))
(export +org-edit-schema+ +org-edit-op-kind+ +org-section-spec-kind+
        OrgStringPair OrgTargetPredicate OrgEditTarget OrgEditPayload
        OrgEditOpKind OrgEditOp OrgEditOpContract
        OrgSectionSpec OrgSectionSpecContract
        OrgEditScopeContract
        org-edit-op? org-section-spec?)

(def +org-edit-schema+ "orgize.org-edit.v1")
(def +org-edit-op-kind+ 'org-edit-op)
(def +org-section-spec-kind+ 'org-section-spec)

(define-type OrgStringPair (Pair String String))
(define-type (OrgTargetPredicate @ Type.) .element?: procedure?)
(define-type OrgEditTarget
  (Nullable (Or (Enum first last) String OrgTargetPredicate)))

(define-type OrgEditOpKind
  (Enum set-todo add-tag remove-tag
        set-planning remove-planning
        upsert-properties delete-properties
        set-checkbox upsert-babel-results
        upsert-section append-section))

(define-type OrgSectionSpec
  (Record kind: [(Exactly +org-section-spec-kind+)]
          schema: [(Exactly +org-edit-schema+)]
          level: [UInt]
          title: [String]
          todo: [(Nullable String)]
          priority: [(Nullable String)]
          cookie: [(Nullable String)]
          tags: [(List String)]
          planning: [(List OrgStringPair)]
          properties: [(List OrgStringPair)]
          body: [(Nullable String)]))

(define-type OrgEditPayload
  (Or (Nullable String)
      OrgStringPair
      (Pair Bool (List OrgStringPair))
      (List String)
      (Pair UInt Bool)
      (Pair String (Nullable String))
      (Pair OrgSectionSpec (Nullable String))))

(define-type OrgEditOp
  (Record kind: [(Exactly +org-edit-op-kind+)]
          schema: [(Exactly +org-edit-schema+)]
          op: [OrgEditOpKind]
          target: [OrgEditTarget]
          payload: [OrgEditPayload]))

(def OrgEditOpContract
  (.cc YuanxuContract.
       identity: 'org-edit/op
       proto: (.o)
       value-contract: OrgEditOp))

(def OrgSectionSpecContract
  (.cc YuanxuContract.
       identity: 'org-edit/section-spec
       proto: (.o)
       value-contract: OrgSectionSpec))

(define-type OrgEditScope
  (Record apply-edit: [(Fun String <- String OrgEditOp)]
          apply-edits: [(Fun String <- String (List OrgEditOp))]))

(def OrgEditScopeContract
  (.cc OrgEditScope identity: 'org-edit/scope))

(def (org-edit-op? v) => :boolean (if (element? OrgEditOp v) #t #f))
(def (org-section-spec? v) => :boolean (if (element? OrgSectionSpec v) #t #f))
