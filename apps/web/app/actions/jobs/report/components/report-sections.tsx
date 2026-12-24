// Barrel re-export for decomposed report workspace sections (P4-T1).
export { reportStatusTone, buildReportWorkflowSteps } from './sections/shared.ts'
export {
  ReportCompletenessRailCard,
  ReportWorkflowActionCard,
  type ReportCompletenessRailCardProps,
  type ReportWorkflowActionCardProps,
} from './sections/workflow.tsx'
export {
  SurveyLineInitForm,
  SurveyLinesPanel,
  type SurveyLineInitFormProps,
  type SurveyLinesPanelProps,
} from './sections/survey-lines.tsx'
export {
  ChecklistsPanel,
  type ChecklistsPanelProps,
  type PreviousChecklistParticular,
} from './sections/checklists.tsx'
export { FindingsPanel, type FindingsPanelProps } from './sections/findings.tsx'
export { OpenVesselFindingsPanel, type OpenVesselFindingsPanelProps } from './sections/open-vessel-findings.tsx'
export { CertificatesPanel, type CertificatesPanelProps } from './sections/certificates.tsx'
export { ReviewHistoryPanel, type ReviewHistoryPanelProps } from './sections/review-history.tsx'
export { OnboardStatementPanel, type OnboardStatementPanelProps } from './sections/onboard-statement.tsx'
