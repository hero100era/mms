import { get, post, put, route } from 'remix/routes'

/**
 * The URL contract, grouped by the controller that owns each group.
 *
 * A nested map in Remix is its own contract: `routes.admin` is served by
 * `actions/admin/controller.tsx`, `routes.mfa.challenge` by `actions/mfa/controller.tsx`, and so on --
 * and `createController` refuses an action for a leaf its map does not own. Two controllers
 * therefore never share one map, which is why every leaf below sits in the group whose
 * controller serves it rather than in one flat object. `app/router.ts` maps each group once,
 * so the ownership check is total at startup instead of "whichever controller registered
 * first".
 *
 * `href()` is unchanged by nesting; only the property path gets longer:
 *
 *   routes.mfa.challenge.href()                     // /mfa
 *   routes.admin.proposals.confirm.href()           // /admin/proposals/confirm
 *   routes.identity.unlink.href()                   // /profile/identities/unlink
 *
 * A leaf that is a page and an action at the same URL stays one route in its group: `mfa`
 * and `stepUp` carry both the GET (`index`/`enrol`) and the POST (`submit`), so the two
 * methods share a path without needing two groups.
 */
export const routes = route({
  // Unauthenticated probes for the orchestrator (see app/health.ts).
  health: get('/healthz'),
  ready: get('/readyz'),

  // Public half only (ADR-0004): PostgREST refreshes its verifier from here, so it
  // must be reachable without a session and must never include private material.
  jwks: get('/.well-known/jwks.json'),

  // Public IMO FAL.5/Circ.39/Rev.2 e-Certificate verification portal (unauthenticated).
  verify: {
    index: get('/verify'),
    lookup: get('/verify/:utn'),
  },

  // The root controller: the shell pages and the staff/password sign-in surface.
  session: {
    home: get('/'),
    login: get('/login'),
    devLogin: get('/dev/login'),
    devLoginSubmit: post('/dev/login'),
    loginPassword: post('/login/password'),
    logout: post('/logout'),
    chooseRole: get('/choose-role'),
    noAccess: get('/no-access'),
    sessionRole: post('/session/role'),
    profile: get('/profile'),
    devMailbox: get('/dev/mailbox'),

    // Credential recovery (I-09).
    forgotPassword: get('/forgot-password'),
    forgotPasswordSubmit: post('/forgot-password'),
    resetPassword: get('/reset-password/:token'),
    resetPasswordSubmit: post('/reset-password/:token'),

    // Self-service sessions & contact profile (I-09, ADR-0036).
    profileContact: post('/profile/contact'),
    profileSessionRevoke: post('/profile/sessions/revoke'),
    profileSessionRevokeAll: post('/profile/sessions/revoke-all'),
  },

  // Identity linking (I-08, flow E) and the invitations that feed it.
  identity: {
    linkInvite: post('/invite/:token/link/:provider'),
    link: post('/profile/identities/link/:provider'),
    unlink: post('/profile/identities/unlink'),
    invite: get('/invite/:token'),
    accept: post('/invite/:token'),
  },

  // Staff sign-in via the external provider, and the round trip back (flow A).
  auth: {
    start: get('/auth/microsoft/start'),
    callback: get('/auth/microsoft/callback'),
    googleStart: get('/auth/google/start'),
    googleCallback: get('/auth/google/callback'),
  },

  // The second factor (H-09) and the step-up that destructive actions require.
  mfa: {
    challenge: get('/mfa'),
    submit: post('/mfa'),
    enrol: get('/mfa/enrol'),
    enrolSubmit: post('/mfa/enrol'),
    stepUp: get('/step-up'),
    stepUpSubmit: post('/step-up'),
    stepUpOAuth: post('/step-up/oauth/:provider'),
  },

  // Break-glass (H-10): the identity signs in dormant and must state a reason before any
  // other page is reachable; activation itself is the POST that creates the window.
  breakGlass: {
    index: get('/break-glass'),
    activate: post('/break-glass/activate'),
    deactivate: post('/break-glass/deactivate'),
  },

  // Organisation and role administration (I-06, H-08, H-13).
  admin: {
    index: get('/admin'),
    positions: get('/admin/positions'),
    positionSet: post('/admin/positions/set'),
    assignments: get('/admin/assignments'),
    assignmentGrant: post('/admin/assignments/grant'),
    assignmentRevoke: post('/admin/assignments/revoke'),
    proposals: {
      index: get('/admin/proposals'),
      confirm: post('/admin/proposals/confirm'),
      bulkConfirm: post('/admin/proposals/bulk-confirm'),
      reject: post('/admin/proposals/reject'),
    },
    externalUsers: {
      index: get('/admin/external-users'),
      create: post('/admin/external-users/create'),
      invite: post('/admin/external-users/invite'),
    },
    organizations: {
      index: get('/admin/organizations'),
      new: get('/admin/organizations/new'),
      create: post('/admin/organizations/create'),
      setResponsibleOffice: post('/admin/organizations/responsible-office'),
      detail: get('/admin/organizations/:id'),
      update: post('/admin/organizations/:id/update'),
      addressUpsert: post('/admin/organizations/:id/addresses'),
      addressRemove: post('/admin/organizations/:id/addresses/remove'),
      memberInvite: post('/admin/organizations/:id/members/invite'),
      memberUpdate: post('/admin/organizations/:id/members/update'),
      memberRevoke: post('/admin/organizations/:id/members/revoke'),
      transferAdmin: post('/admin/organizations/:id/transfer-admin'),
    },
    orgUnits: {
      index: get('/admin/org-units'),
      create: post('/admin/org-units/create'),
      update: post('/admin/org-units/update'),
      close: post('/admin/org-units/close'),
      coverageSet: post('/admin/org-units/coverage/set'),
      coverageEnd: post('/admin/org-units/coverage/end'),
      routingSet: post('/admin/org-units/routing/set'),
      aliasUpsert: post('/admin/org-units/aliases/upsert'),
      aliasDelete: post('/admin/org-units/aliases/delete'),
      bulkSync: post('/admin/org-units/bulk-sync'),
    },
    applicabilityRules: {
      index: get('/admin/applicability-rules'),
      create: post('/admin/applicability-rules/create'),
      delete: post('/admin/applicability-rules/delete'),
    },
    retroactiveRequirements: {
      index: get('/admin/retroactive-requirements'),
      save: post('/admin/retroactive-requirements/save'),
      publish: post('/admin/retroactive-requirements/publish'),
      withdraw: post('/admin/retroactive-requirements/withdraw'),
      rollout: post('/admin/retroactive-requirements/rollout'),
    },
    flagDelegations: {
      index: get('/admin/flag-delegations'),
      instrumentCreate: post('/admin/flag-delegations/instruments/create'),
      instrumentSubmit: post('/admin/flag-delegations/instruments/submit'),
      instrumentApprove: post('/admin/flag-delegations/instruments/approve'),
      instrumentSuspend: post('/admin/flag-delegations/instruments/suspend'),
      certMatrixSave: post('/admin/flag-delegations/matrix/certificates/save'),
      nationalCertAdd: post('/admin/flag-delegations/matrix/certificates/national-add'),
      surveyMatrixSave: post('/admin/flag-delegations/matrix/surveys/save'),
      nationalSurveyAdd: post('/admin/flag-delegations/matrix/surveys/national-add'),
      planMatrixSave: post('/admin/flag-delegations/matrix/plans/save'),
      nationalPlanAdd: post('/admin/flag-delegations/matrix/plans/national-add'),
      conventionCreate: post('/admin/flag-delegations/conventions/create'),
      conventionSubmit: post('/admin/flag-delegations/conventions/submit'),
      conventionApprove: post('/admin/flag-delegations/conventions/approve'),
    },
    qualifications: {
      index: get('/admin/qualifications'),
      flagGrant: post('/admin/qualifications/flags/grant'),
      flagSuspend: post('/admin/qualifications/flags/suspend'),
      flagReinstate: post('/admin/qualifications/flags/reinstate'),
      flagRevoke: post('/admin/qualifications/flags/revoke'),
      reminders: post('/admin/qualifications/reminders'),
      saveMatrix: post('/admin/qualifications/matrix/save'),
      upsertMatrixRow: post('/admin/qualifications/matrix/rows'),
      profileSave: post('/admin/qualifications/profile'),
      batchEnroll: post('/admin/qualifications/enroll-batch'),
      complianceSweep: post('/admin/qualifications/compliance-sweep'),
      remedialOpen: post('/admin/qualifications/remedial/open'),
      remedialRequirementComplete: post('/admin/qualifications/remedial/requirement-complete'),
      remedialReinstate: post('/admin/qualifications/remedial/reinstate'),
    },
    trainingCatalog: {
      index: get('/admin/training-catalog'),
      courseUpsert: post('/admin/training-catalog/courses/upsert'),
      courseDelete: post('/admin/training-catalog/courses/delete'),
      moduleUpsert: post('/admin/training-catalog/modules/upsert'),
      depUpsert: post('/admin/training-catalog/dependencies/upsert'),
      depDelete: post('/admin/training-catalog/dependencies/delete'),
      mapUpsert: post('/admin/training-catalog/mappings/upsert'),
      mapDelete: post('/admin/training-catalog/mappings/delete'),
    },
    classNotations: {
      index: get('/admin/class-notations'),
      notationUpsert: post('/admin/class-notations/notations/upsert'),
      notationDelete: post('/admin/class-notations/notations/delete'),
      paramUpsert: post('/admin/class-notations/parameters/upsert'),
      paramDelete: post('/admin/class-notations/parameters/delete'),
      surveyReqUpsert: post('/admin/class-notations/survey-requirements/upsert'),
      surveyReqDelete: post('/admin/class-notations/survey-requirements/delete'),
      compatUpsert: post('/admin/class-notations/compatibilities/upsert'),
      compatDelete: post('/admin/class-notations/compatibilities/delete'),
      renderingUpsert: post('/admin/class-notations/renderings/upsert'),
      renderingDelete: post('/admin/class-notations/renderings/delete'),
    },
    breakdownTemplates: {
      index: get('/admin/breakdown-templates'),
      templateCreate: post('/admin/breakdown-templates/create'),
      templateUpdate: post('/admin/breakdown-templates/update'),
      templateDelete: post('/admin/breakdown-templates/delete'),
      templatePublish: post('/admin/breakdown-templates/publish'),
      templateRetire: post('/admin/breakdown-templates/retire'),
      nodeUpsert: post('/admin/breakdown-templates/nodes/upsert'),
      nodeDelete: post('/admin/breakdown-templates/nodes/delete'),
      particularUpsert: post('/admin/breakdown-templates/particulars/upsert'),
      particularDelete: post('/admin/breakdown-templates/particulars/delete'),
      surveyItemUpsert: post('/admin/breakdown-templates/survey-items/upsert'),
      surveyItemDelete: post('/admin/breakdown-templates/survey-items/delete'),
    },
    admissionRules: {
      index: get('/admin/admission-rules'),
      upsert: post('/admin/admission-rules/upsert'),
      toggle: post('/admin/admission-rules/:id/toggle'),
      addCondition: post('/admin/admission-rules/:id/conditions/add'),
      deleteCondition: post('/admin/admission-rules/conditions/:condId/delete'),
    },
    certificateTemplates: {
      index: get('/admin/certificate-templates'),
      upsert: post('/admin/certificate-templates/upsert'),
      publish: post('/admin/certificate-templates/publish'),
      retire: post('/admin/certificate-templates/retire'),
      clone: post('/admin/certificate-templates/clone'),
      preview: get('/admin/certificate-templates/:code/preview'),
    },
    checklistTemplates: {
      index: get('/admin/checklist-templates'),
      templateUpsert: post('/admin/checklist-templates/upsert'),
      templateStatus: post('/admin/checklist-templates/status'),
      templateDelete: post('/admin/checklist-templates/delete'),
      versionClone: post('/admin/checklist-templates/versions/clone'),
      versionPublish: post('/admin/checklist-templates/versions/publish'),
      versionRetire: post('/admin/checklist-templates/versions/retire'),
      sectionUpsert: post('/admin/checklist-templates/sections/upsert'),
      sectionDelete: post('/admin/checklist-templates/sections/delete'),
      itemUpsert: post('/admin/checklist-templates/items/upsert'),
      itemDelete: post('/admin/checklist-templates/items/delete'),
      particularUpsert: post('/admin/checklist-templates/particulars/upsert'),
      particularDelete: post('/admin/checklist-templates/particulars/delete'),
      conditionUpsert: post('/admin/checklist-templates/conditions/upsert'),
      conditionDelete: post('/admin/checklist-templates/conditions/delete'),
      sectionConditionUpsert: post('/admin/checklist-templates/section-conditions/upsert'),
      sectionConditionDelete: post('/admin/checklist-templates/section-conditions/delete'),
      workflowUpsert: post('/admin/checklist-templates/workflows/upsert'),
      workflowDelete: post('/admin/checklist-templates/workflows/delete'),
    },
  },

  // RO Code / ADR-0030: Qualifications wallet, theoretical training records & course catalog.
  training: {
    index: get('/training'),
    submit: post('/training/submit'),
    verify: post('/training/verify'),
    practicalSignOff: post('/training/practical/sign-off'),
    monitoringCreate: post('/training/monitoring/create'),
    planCreate: post('/training/plans/create'),
    moduleExamine: post('/training/plans/examine'),
    moduleTutorConfirm: post('/training/plans/tutor-confirm'),
    planGrantTarget: post('/training/plans/grant-target'),
    planNew: get('/training/plans/new'),
    planDetail: get('/training/plans/:planId'),
    planApprove: post('/training/plans/approve'),
    planReject: post('/training/plans/reject'),
    moduleCreditRequest: post('/training/plans/credit-request'),
    moduleCreditApprove: post('/training/plans/credit-approve'),
    planRecommendTarget: post('/training/plans/recommend-target'),
    monitoringIndex: get('/training/monitoring'),
    monitoringReview: post('/training/monitoring/review'),
    complianceIndex: get('/training/compliance'),
    remedialOpen: post('/training/compliance/remedial/open'),
    remedialRequirementComplete: post('/training/compliance/remedial/requirement-complete'),
    remedialProposeReinstatement: post('/training/compliance/propose-reinstatement'),
    remedialReinstate: post('/training/compliance/remedial/reinstate'),
    dossier: get('/training/dossier/:userId'),
  },

  // ADR-0035: Internal organization chart & reporting hierarchy.
  orgChart: {
    index: get('/org-chart'),
    node: get('/org-chart/node/:userId'),
  },

  // External company portal (ADR-0036): company directory, contacts, and delegated org_admin management.
  company: {
    index: get('/company'),
    update: post('/company/update'),
    addressUpsert: post('/company/addresses'),
    addressRemove: post('/company/addresses/remove'),
    memberInvite: post('/company/members/invite'),
    memberUpdate: post('/company/members/update'),
    memberRevoke: post('/company/members/revoke'),
    transferAdmin: post('/company/transfer-admin'),
  },

  // Uploads (S-03, H-05). `quarantine` is the one leaf served without a CSRF token: the
  // browser PUTs straight to storage through a write-only SAS, so there is no form and no
  // same-origin page to bind a token to. The exemption is derived from THIS leaf by
  // `app/csrf-exemption.ts`, never from a hand-written path prefix, so renaming the route
  // cannot silently move or widen the exemption.
  uploads: {
    prepare: post('/api/uploads/prepare'),
    quarantine: put('/uploads/quarantine/:uploadId'),
    finalize: post('/api/uploads/finalize'),
    promote: post('/api/uploads/promote/:versionId'),
    scan: post('/api/uploads/scan/:versionId'),
    documentDownload: get('/documents/:documentId/versions/:versionId/download'),
  },

  // Plan Approval Management (ADR-0046).
  planApproval: {
    index: get('/plan-approval'),
    new: get('/plan-approval/new'),
    create: post('/plan-approval/new'),
    detail: get('/plan-approval/:id'),
    projectSetStatus: post('/plan-approval/:id/status'),
    contractCreate: post('/plan-approval/:id/contracts'),
    vesselAdd: post('/plan-approval/:id/vessels'),
    disciplineCreate: post('/plan-approval/:id/disciplines'),
    disciplineAssign: post('/plan-approval/:id/disciplines/:disciplineId/assign'),
    disciplineClose: post('/plan-approval/:id/disciplines/:disciplineId/close'),
    disciplineAssignableStaff: get('/plan-approval/:id/disciplines/:disciplineId/assignable-staff/:slot'),
    documentRegister: post('/plan-approval/:id/documents'),
    documentDetail: get('/plan-approval/:id/documents/:docId'),
    documentStageForLetter: post('/plan-approval/:id/documents/:docId/stage-letter'),
    revisionAttach: post('/plan-approval/:id/revisions'),
    revisionAttachStamped: post('/plan-approval/:id/revisions/stamped'),
    revisionDetach: post('/plan-approval/:id/revisions/:revId/detach'),
    submissionCreate: post('/plan-approval/:id/submissions'),
    submissionSubmit: post('/plan-approval/:id/submissions/:subId/submit'),
    submissionAcknowledge: post('/plan-approval/:id/submissions/:subId/acknowledge'),
    commentCreate: post('/plan-approval/:id/comments'),
    commentRespond: post('/plan-approval/:id/comments/:commentId/respond'),
    commentClose: post('/plan-approval/:id/comments/:commentId/close'),
    letterCreate: post('/plan-approval/:id/letters'),
    letterAddItem: post('/plan-approval/:id/letters/:letterId/items'),
    letterRemoveItem: post('/plan-approval/:id/letters/:letterId/items/:itemId/remove'),
    letterIssue: post('/plan-approval/:id/letters/:letterId/issue'),
    surveyAttentionVerify: post('/plan-approval/:id/survey-attention/:savId/verify'),
  },

  // Fleet / vessel register and particulars.
  ships: {
    certificatePdf: get('/ships/:id/certificates/:certificateId/pdf'),
    certificateIssue: post('/ships/:id/certificates/:certificateId/issue'),
    index: get('/ships'),
    new: get('/ships/new'),
    create: post('/ships/create'),
    detail: get('/ships/:id'),
    setResponsibleOffice: post('/ships/:id/responsible-office'),
    setClassificationSociety: post('/ships/:id/classification-society'),
    syncRetroactiveRequirements: post('/ships/:id/retroactive-requirements/sync'),
    setRetroactiveRequirementStatus: post('/ships/:id/retroactive-requirements/status'),
    updateParticulars: post('/ships/:id/particulars'),
    shipTypeAdd: post('/ships/:id/types/add'),
    shipTypeRemove: post('/ships/:id/types/:shipTypeId/remove'),
    applicabilityCreate: post('/ships/:id/applicability/create'),
    applicabilityActivate: post('/ships/:id/applicability/:assessmentId/activate'),
    admissionCreate: post('/ships/:id/admission/create'),
    admissionSubmit: post('/ships/:id/admission/:assessmentId/submit'),
    admissionApproveScope: post('/ships/:id/admission/:assessmentId/approve-scope'),
    admissionUpdateRequirement: post('/ships/:id/admission/requirements/:requirementId/update'),
    admissionAddRequirement: post('/ships/:id/admission/:assessmentId/requirements/add'),
    admissionRemoveRequirement: post('/ships/:id/admission/requirements/:requirementId/remove'),
    admissionCreateRequest: post('/ships/:id/admission/:assessmentId/create-request'),
    admissionCreateFinalEntryMsJob: post('/ships/:id/admission/:assessmentId/create-final-entry-ms-job'),
    admissionDecide: post('/ships/:id/admission/:assessmentId/decide'),
    notationRequest: post('/ships/:id/notations/request'),
    notationAssign: post('/ships/:id/notations/:notationId/assign'),
    notationSuspend: post('/ships/:id/notations/:notationId/suspend'),
    notationReinstate: post('/ships/:id/notations/:notationId/reinstate'),
    notationWithdraw: post('/ships/:id/notations/:notationId/withdraw'),
    notationCancel: post('/ships/:id/notations/:notationId/cancel'),
    notationAmend: post('/ships/:id/notations/:notationId/amend'),
    notationConvert: post('/ships/:id/notations/:notationId/convert'),
    notationBulkTransfer: post('/ships/:id/notations/bulk-transfer'),
  },

  shipBreakdown: {
    index: get('/ships/:id/breakdown'),
    tree: get('/ships/:id/breakdown/tree'),
    instantiate: post('/ships/:id/breakdown/instantiate'),
    clone: post('/ships/:id/breakdown/clone'),
    nodeAdd: post('/ships/:id/breakdown/nodes/add'),
    nodeUpdate: post('/ships/:id/breakdown/nodes/:nodeId/update'),
    nodeMove: post('/ships/:id/breakdown/nodes/:nodeId/move'),
    nodeParticularsSave: post('/ships/:id/breakdown/nodes/:nodeId/particulars'),
    nodeRemove: post('/ships/:id/breakdown/nodes/:nodeId/remove'),
    nodeReplace: post('/ships/:id/breakdown/nodes/:nodeId/replace'),
    templateUpgrade: post('/ships/:id/breakdown/upgrade'),
    conditionRecord: post('/ships/:id/breakdown/nodes/:nodeId/condition'),
  },

  // SLICE-01: the external survey request and the station triage queue.
  requests: {
    index: get('/requests'),
    new: get('/requests/new'),
    create: post('/requests/create'),
    detail: get('/requests/:id'),
    edit: get('/requests/:id/edit'),
    update: post('/requests/:id/edit'),
    submit: post('/requests/:id/submit'),
    recall: post('/requests/:id/recall'),
    cancel: post('/requests/:id/cancel'),
  },
  // Dedicated per-stream workflow workspaces sharing the 2-column layout.
  surveys: {
    index: get('/surveys'),
    new: get('/surveys/new'),
    detail: get('/surveys/:id'),
  },
  audits: {
    index: get('/audits'),
    new: get('/audits/new'),
    detail: get('/audits/:id'),
  },
  testing: {
    index: get('/testing'),
    new: get('/testing/new'),
    detail: get('/testing/:id'),
  },
  newbuildings: {
    index: get('/newbuildings'),
    new: get('/newbuildings/new'),
    detail: get('/newbuildings/:id'),
  },
  msjobs: {
    index: get('/msjobs'),
    new: get('/msjobs/new'),
    detail: get('/msjobs/:id'),
  },
  // ADR-0029 Phases 2-5: Multi-stream jobs, dual assignment, technical review, manual_support, attendance & billing.
  jobs: {
    index: get('/jobs'),
    new: get('/jobs/new'),
    create: post('/jobs/create'),
    detail: get('/jobs/:id'),
    updateDescription: post('/jobs/:id/description'),
    updateDates: post('/jobs/:id/dates'),
    assign: post('/jobs/:id/assign'),
    reassignLead: post('/jobs/:id/reassign-lead'),
    reassignReviewer: post('/jobs/:id/reassign-reviewer'),
    participantSet: post('/jobs/:id/participants'),
    practicalLog: post('/jobs/:id/practical-training'),
    monitoringRecord: post('/jobs/:id/activity-monitoring'),
    start: post('/jobs/:id/start'),
    submitReview: post('/jobs/:id/submit-review'),
    review: post('/jobs/:id/review'),
    attendance: post('/jobs/:id/attendance'),
    billing: post('/jobs/:id/billing'),
    scopeUpsert: post('/jobs/:id/scope/upsert'),
    scopeRemove: post('/jobs/:id/scope/remove'),
    findingPostpone: post('/jobs/findings/:id/postpone'),
    findingClose: post('/jobs/findings/:id/close'),
  },
  // ADR-0039: Survey Job Reporting Workflow, Workbench, Worklist, and Client Portal
  jobReports: {
    worklist: get('/reports/worklist'),
    clientPortal: get('/portal/reports'),
    open: post('/jobs/:id/reports/open'),
    detail: get('/reports/:reportId'),
    surveyLineUpsert: post('/reports/:reportId/survey-lines/upsert'),
    surveyLineReset: post('/reports/:reportId/survey-lines/reset'),
    surveyLineRemove: post('/reports/:reportId/survey-lines/remove'),
    surveyLineInit: post('/reports/:reportId/survey-lines/initialize'),
    surveyExtensionGrant: post('/reports/:reportId/survey-lines/extension'),
    checklistUpsert: post('/reports/:reportId/checklists/upsert'),
    checklistBatch: post('/reports/:reportId/checklists/batch'),
    particularUpdate: post('/reports/:reportId/checklists/particular'),
    checklistAdHocAdd: post('/reports/:reportId/checklists/ad-hoc'),
    checklistCreateFinding: post('/reports/:reportId/checklists/create-finding'),
    checklistEvidenceAttach: post('/reports/:reportId/checklists/evidence/attach'),
    checklistEvidenceRemove: post('/reports/:reportId/checklists/evidence/remove'),
    findingUpsert: post('/reports/:reportId/findings/upsert'),
    findingRemove: post('/reports/:reportId/findings/remove'),
    continuousSurveyUpsert: post('/reports/:reportId/continuous-survey/upsert'),
    continuousSurveyBulkStage: post('/reports/:reportId/continuous-survey/bulk-stage'),
    continuousSurveyRemove: post('/reports/:reportId/continuous-survey/remove'),
    certificateUpsert: post('/reports/:reportId/certificates/upsert'),
    certificateRemove: post('/reports/:reportId/certificates/remove'),
    certificateReplace: post('/reports/:reportId/certificates/replace'),
    certificatePdf: get('/reports/:reportId/certificates/:lineId/pdf'),
    certificateIssue: post('/reports/:reportId/certificates/:lineId/issue'),
    onboardApprove: post('/reports/:reportId/onboard-approve'),
    statementAcknowledge: post('/reports/:reportId/statements/acknowledge'),
    statementReissue: post('/reports/:reportId/statements/reissue'),
    submit: post('/reports/:reportId/submit'),
    countersign: post('/reports/:reportId/countersign'),
    review: post('/reports/:reportId/review'),
    release: post('/reports/:reportId/release'),
    priorSurveySave: post('/reports/:reportId/prior-surveys/save'),
    priorSurveyDelete: post('/reports/:reportId/prior-surveys/:priorSurveyId/delete'),
    approveAndRelease: post('/reports/:reportId/approve-and-release'),
    amend: post('/reports/:reportId/amend'),
  },
  // Operational per-vessel Flag queues (Case-by-Case authorizations & Flag Admin-issued certificates).
  flagOperations: {
    index: get('/flag-operations'),
    caseAuthCreate: post('/flag-operations/case-authorizations/create'),
    caseAuthSubmit: post('/flag-operations/case-authorizations/submit'),
    caseAuthApprove: post('/flag-operations/case-authorizations/approve'),
    externalAdminSubmit: post('/flag-operations/external-admin/submit'),
    externalAdminRecord: post('/flag-operations/external-admin/record'),
  },
  staff: {
    search: get('/staff/search'),
  },
  triage: {
    queue: get('/triage'),
    detail: get('/triage/:id'),
    accept: post('/triage/:id/accept'),
    clarify: post('/triage/:id/clarify'),
    reject: post('/triage/:id/reject'),
    transfer: post('/triage/:id/transfer'),
  },
})
