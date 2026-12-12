import type { JobType } from '@mms/pgrst-client'
import { routes } from '../routes.ts'

export type JobWorkspaceSection =
  | 'ship_info'
  | 'job_info'
  | 'latest_job_info'
  | 'participants'
  | 'scope'
  | 'prep_docs'
  | 'continuous_survey'
  | 'checklists'
  | 'findings'
  | 'surveys'
  | 'certificates'
  | 'statement'
  | 'approval'
  | 'attach_docs'
  | 'training_audit'
  | 'report_hours'
  | 'invoices'

export const LEGACY_SECTION_ALIASES: Record<string, JobWorkspaceSection> = {
  overview: 'job_info',
  survey_lines: 'surveys',
  attendance: 'report_hours',
  review: 'approval',
  training: 'training_audit',
}

export const ALL_WORKSPACE_SECTIONS = new Set<JobWorkspaceSection>([
  'ship_info',
  'job_info',
  'latest_job_info',
  'participants',
  'scope',
  'prep_docs',
  'continuous_survey',
  'checklists',
  'findings',
  'surveys',
  'certificates',
  'statement',
  'approval',
  'attach_docs',
  'training_audit',
  'report_hours',
  'invoices',
])

export function resolveWorkspaceSection(raw: string | null | undefined): JobWorkspaceSection {
  if (!raw) return 'job_info'
  let aliased = LEGACY_SECTION_ALIASES[raw]
  if (aliased) return aliased
  if (ALL_WORKSPACE_SECTIONS.has(raw as JobWorkspaceSection)) {
    return raw as JobWorkspaceSection
  }
  return 'job_info'
}

export interface StreamMenuSubItemDef {
  key: JobWorkspaceSection
  label: string
  requiresReport?: boolean
}

export interface StreamMenuGroupDef {
  key: 'information' | 'preparation' | 'execution' | 'conclusion' | 'fees'
  label: string
  items: StreamMenuSubItemDef[]
}

export interface JobStreamConfig {
  jobType: JobType
  slug: 'surveys' | 'audits' | 'testing' | 'approvals' | 'newbuildings' | 'msjobs'
  label: string
  singularLabel: string
  shortCode: string
  description: string
  hasReportWorkflow: boolean
  isFieldStream: boolean
  supportsOnboardStatement: boolean
  /** 2-level left-column menu groups tailored to this stream's domain workflow */
  menuGroups: StreamMenuGroupDef[]
  /** Labels tailored per stream for the reporting & execution sections */
  sectionLabels: {
    overview: string
    lines: string
    checklists: string
    findings: string
    certificates: string
    statement: string
    attendanceBilling: string
    reviewHistory: string
    trainingAudit: string
  }
}

export const JOB_STREAM_CONFIGS: Record<JobType, JobStreamConfig> = {
  survey: {
    jobType: 'survey',
    slug: 'surveys',
    label: 'Surveys',
    singularLabel: 'Survey Job',
    shortCode: 'SURVEY',
    description: 'Classification and statutory vessel surveys, checklists, findings, onboard statements, and certificate actions.',
    hasReportWorkflow: true,
    isFieldStream: true,
    supportsOnboardStatement: true,
    menuGroups: [
      {
        key: 'information',
        label: 'Information',
        items: [
          { key: 'ship_info', label: 'Ship Info' },
          { key: 'job_info', label: 'Job Info' },
          { key: 'latest_job_info', label: 'Latest Job Info' },
        ],
      },
      {
        key: 'preparation',
        label: 'Survey Preparation',
        items: [
          { key: 'participants', label: 'Survey Participants' },
          { key: 'scope', label: 'Survey Scope' },
          { key: 'prep_docs', label: 'Preparation Documents' },
          { key: 'continuous_survey', label: 'Continuous Survey Items' },
        ],
      },
      {
        key: 'execution',
        label: 'Survey Execution',
        items: [
          { key: 'checklists', label: 'Checklists', requiresReport: true },
          { key: 'findings', label: 'Findings & Conditions', requiresReport: true },
          { key: 'surveys', label: 'Surveys', requiresReport: true },
          { key: 'certificates', label: 'Certificates', requiresReport: true },
          { key: 'statement', label: 'Statement', requiresReport: true },
        ],
      },
      {
        key: 'conclusion',
        label: 'Job Conclusion',
        items: [
          { key: 'approval', label: 'Job Approval' },
          { key: 'attach_docs', label: 'Attach Documents' },
          { key: 'training_audit', label: 'Training & Audit Trail' },
        ],
      },
      {
        key: 'fees',
        label: 'Statement of Fees',
        items: [
          { key: 'report_hours', label: 'Report Hours' },
          { key: 'invoices', label: 'Invoices' },
        ],
      },
    ],
    sectionLabels: {
      overview: 'Job Info',
      lines: 'Surveys',
      checklists: 'Checklists',
      findings: 'Findings & Conditions',
      certificates: 'Certificates',
      statement: 'Onboard Survey Statement',
      attendanceBilling: 'Statement of Fees',
      reviewHistory: 'Job Approval & History',
      trainingAudit: 'Training & Audit Trail',
    },
  },
  audit: {
    jobType: 'audit',
    slug: 'audits',
    label: 'Audits',
    singularLabel: 'Audit Job',
    shortCode: 'AUDIT',
    description: 'ISM, ISPS, and MLC shipboard and company DOC audits, non-conformities, onboard audit statements, and audit reports.',
    hasReportWorkflow: true,
    isFieldStream: true,
    supportsOnboardStatement: true,
    menuGroups: [
      {
        key: 'information',
        label: 'Information',
        items: [
          { key: 'ship_info', label: 'Ship / DOC Info' },
          { key: 'job_info', label: 'Job Info' },
          { key: 'latest_job_info', label: 'Latest Audit Info' },
        ],
      },
      {
        key: 'preparation',
        label: 'Audit Preparation',
        items: [
          { key: 'participants', label: 'Audit Team' },
          { key: 'scope', label: 'Audit Scope' },
          { key: 'prep_docs', label: 'Preparation Documents' },
        ],
      },
      {
        key: 'execution',
        label: 'Audit Execution',
        items: [
          { key: 'checklists', label: 'Audit Checklists', requiresReport: true },
          { key: 'findings', label: 'Non-Conformities & Obs.', requiresReport: true },
          { key: 'surveys', label: 'Audits', requiresReport: true },
          { key: 'certificates', label: 'Audit Certificates', requiresReport: true },
          { key: 'statement', label: 'Statement', requiresReport: true },
        ],
      },
      {
        key: 'conclusion',
        label: 'Job Conclusion',
        items: [
          { key: 'approval', label: 'Audit Approval' },
          { key: 'attach_docs', label: 'Attach Documents' },
          { key: 'training_audit', label: 'Training & Audit Trail' },
        ],
      },
      {
        key: 'fees',
        label: 'Statement of Fees',
        items: [
          { key: 'report_hours', label: 'Report Hours' },
          { key: 'invoices', label: 'Invoices' },
        ],
      },
    ],
    sectionLabels: {
      overview: 'Job Info',
      lines: 'Audit Lines',
      checklists: 'Audit Checklists',
      findings: 'Non-Conformities & Obs.',
      certificates: 'Audit Certificates',
      statement: 'Onboard Audit Statement',
      attendanceBilling: 'Statement of Fees',
      reviewHistory: 'Audit Approval & History',
      trainingAudit: 'Training & Audit Trail',
    },
  },
  mc_testing: {
    jobType: 'mc_testing',
    slug: 'testing',
    label: 'MC Testing',
    singularLabel: 'MC Testing Job',
    shortCode: 'TESTING',
    description: 'Marine component, material, and factory/lab testing inspections, witness statements, and test certificates.',
    hasReportWorkflow: true,
    isFieldStream: true,
    supportsOnboardStatement: true,
    menuGroups: [
      {
        key: 'information',
        label: 'Information',
        items: [
          { key: 'ship_info', label: 'Target / Vessel Info' },
          { key: 'job_info', label: 'Job Info' },
          { key: 'latest_job_info', label: 'Latest Test Info' },
        ],
      },
      {
        key: 'preparation',
        label: 'Test Preparation',
        items: [
          { key: 'participants', label: 'Inspection Team' },
          { key: 'scope', label: 'Test Scope' },
          { key: 'prep_docs', label: 'Preparation Documents' },
        ],
      },
      {
        key: 'execution',
        label: 'Test Execution',
        items: [
          { key: 'checklists', label: 'Test Checklists', requiresReport: true },
          { key: 'findings', label: 'Deficiencies & Notes', requiresReport: true },
          { key: 'surveys', label: 'Test Lines', requiresReport: true },
          { key: 'certificates', label: 'Test Certificates', requiresReport: true },
          { key: 'statement', label: 'Statement', requiresReport: true },
        ],
      },
      {
        key: 'conclusion',
        label: 'Job Conclusion',
        items: [
          { key: 'approval', label: 'Job Approval' },
          { key: 'attach_docs', label: 'Attach Documents' },
          { key: 'training_audit', label: 'Audit Trail' },
        ],
      },
      {
        key: 'fees',
        label: 'Statement of Fees',
        items: [
          { key: 'report_hours', label: 'Report Hours' },
          { key: 'invoices', label: 'Invoices' },
        ],
      },
    ],
    sectionLabels: {
      overview: 'Job Info',
      lines: 'Test Lines',
      checklists: 'Test Checklists',
      findings: 'Deficiencies & Notes',
      certificates: 'Test Certificates',
      statement: 'Inspection Witness Statement',
      attendanceBilling: 'Statement of Fees',
      reviewHistory: 'Job Approval & History',
      trainingAudit: 'Audit Trail',
    },
  },
  pac: {
    jobType: 'pac',
    slug: 'approvals',
    label: 'Plan Approvals (PAC)',
    singularLabel: 'Plan Approval Job',
    shortCode: 'PAC',
    description: 'Drawing appraisal, rule compliance verification, appraisal comments, and approval letters.',
    hasReportWorkflow: true,
    isFieldStream: false,
    supportsOnboardStatement: false,
    menuGroups: [
      {
        key: 'information',
        label: 'Information',
        items: [
          { key: 'ship_info', label: 'Ship / Project Info' },
          { key: 'job_info', label: 'Job Info' },
          { key: 'latest_job_info', label: 'Latest PAC Info' },
        ],
      },
      {
        key: 'preparation',
        label: 'Appraisal Preparation',
        items: [
          { key: 'participants', label: 'Appraisal Team' },
          { key: 'scope', label: 'Appraisal Scope' },
          { key: 'prep_docs', label: 'Submitted Drawings' },
        ],
      },
      {
        key: 'execution',
        label: 'Appraisal Execution',
        items: [
          { key: 'checklists', label: 'Rule Checklists', requiresReport: true },
          { key: 'findings', label: 'Appraisal Comments', requiresReport: true },
          { key: 'surveys', label: 'Appraisal Items', requiresReport: true },
          { key: 'certificates', label: 'Approval Letters / Certs', requiresReport: true },
        ],
      },
      {
        key: 'conclusion',
        label: 'Job Conclusion',
        items: [
          { key: 'approval', label: 'PAC Approval' },
          { key: 'attach_docs', label: 'Attach Documents' },
          { key: 'training_audit', label: 'Audit Trail' },
        ],
      },
      {
        key: 'fees',
        label: 'Statement of Fees',
        items: [
          { key: 'report_hours', label: 'Appraisal Hours' },
          { key: 'invoices', label: 'Invoices' },
        ],
      },
    ],
    sectionLabels: {
      overview: 'Job Info',
      lines: 'Appraisal Items',
      checklists: 'Rule Checklists',
      findings: 'Appraisal Comments',
      certificates: 'Approval Letters / Certs',
      statement: 'Appraisal Statement',
      attendanceBilling: 'Statement of Fees',
      reviewHistory: 'PAC Approval & History',
      trainingAudit: 'Audit Trail',
    },
  },
  newbuilding: {
    jobType: 'newbuilding',
    slug: 'newbuildings',
    label: 'Newbuildings',
    singularLabel: 'Newbuilding Job',
    shortCode: 'NEWBUILD',
    description: 'Shipyard supervision, stage sub-jobs, keel/launch/trial inspections, yard statements, and delivery reports.',
    hasReportWorkflow: true,
    isFieldStream: true,
    supportsOnboardStatement: true,
    menuGroups: [
      {
        key: 'information',
        label: 'Information',
        items: [
          { key: 'ship_info', label: 'Ship / Yard Info' },
          { key: 'job_info', label: 'Job & Stage Sub-Jobs' },
          { key: 'latest_job_info', label: 'Latest Stage Info' },
        ],
      },
      {
        key: 'preparation',
        label: 'Stage Preparation',
        items: [
          { key: 'participants', label: 'Yard Team' },
          { key: 'scope', label: 'Stage Scope' },
          { key: 'prep_docs', label: 'Preparation Documents' },
          { key: 'continuous_survey', label: 'Breakdown Items' },
        ],
      },
      {
        key: 'execution',
        label: 'Stage Execution',
        items: [
          { key: 'checklists', label: 'Yard Checklists', requiresReport: true },
          { key: 'findings', label: 'Yard Findings', requiresReport: true },
          { key: 'surveys', label: 'Stage Surveys', requiresReport: true },
          { key: 'certificates', label: 'Delivery Certificates', requiresReport: true },
          { key: 'statement', label: 'Statement', requiresReport: true },
        ],
      },
      {
        key: 'conclusion',
        label: 'Job Conclusion',
        items: [
          { key: 'approval', label: 'Stage Approval' },
          { key: 'attach_docs', label: 'Attach Documents' },
          { key: 'training_audit', label: 'Training & Audit Trail' },
        ],
      },
      {
        key: 'fees',
        label: 'Statement of Fees',
        items: [
          { key: 'report_hours', label: 'Report Hours' },
          { key: 'invoices', label: 'Invoices' },
        ],
      },
    ],
    sectionLabels: {
      overview: 'Job & Stage Sub-Jobs',
      lines: 'Stage Surveys',
      checklists: 'Yard Checklists',
      findings: 'Yard Findings',
      certificates: 'Delivery Certificates',
      statement: 'Yard Survey Statement',
      attendanceBilling: 'Statement of Fees',
      reviewHistory: 'Stage Approval & History',
      trainingAudit: 'Training & Audit Trail',
    },
  },
  manual_support: {
    jobType: 'manual_support',
    slug: 'msjobs',
    label: 'Manual Support',
    singularLabel: 'Manual Support Job',
    shortCode: 'MS-JOB',
    description: 'Four-eyes controlled register adjustments and staged mutations executed upon reviewer sign-off.',
    hasReportWorkflow: false,
    isFieldStream: false,
    supportsOnboardStatement: false,
    menuGroups: [
      {
        key: 'information',
        label: 'Information',
        items: [
          { key: 'ship_info', label: 'Target Record Info' },
          { key: 'job_info', label: 'Job & Staged Diff' },
          { key: 'latest_job_info', label: 'Latest Jobs' },
        ],
      },
      {
        key: 'preparation',
        label: 'Preparation',
        items: [
          { key: 'participants', label: 'Participants' },
          { key: 'attach_docs', label: 'Supporting Documents' },
        ],
      },
      {
        key: 'conclusion',
        label: 'Job Conclusion',
        items: [
          { key: 'approval', label: 'Independent Review' },
          { key: 'training_audit', label: 'Audit Trail' },
        ],
      },
      {
        key: 'fees',
        label: 'Statement of Fees',
        items: [
          { key: 'invoices', label: 'Invoices' },
        ],
      },
    ],
    sectionLabels: {
      overview: 'Job & Staged Diff',
      lines: 'Scope',
      checklists: 'Checklists',
      findings: 'Findings',
      certificates: 'Certificates',
      statement: 'Statement',
      attendanceBilling: 'Statement of Fees',
      reviewHistory: 'Independent Review',
      trainingAudit: 'Audit Trail',
    },
  },
}

export const ALL_JOB_STREAMS: JobStreamConfig[] = [
  JOB_STREAM_CONFIGS.survey,
  JOB_STREAM_CONFIGS.audit,
  JOB_STREAM_CONFIGS.mc_testing,
  JOB_STREAM_CONFIGS.pac,
  JOB_STREAM_CONFIGS.newbuilding,
  JOB_STREAM_CONFIGS.manual_support,
]

export function getStreamConfig(jobType: string): JobStreamConfig {
  return JOB_STREAM_CONFIGS[jobType as JobType] ?? JOB_STREAM_CONFIGS.survey
}

export function streamIndexHref(jobType: JobType): string {
  switch (jobType) {
    case 'survey':
      return routes.surveys.index.href()
    case 'audit':
      return routes.audits.index.href()
    case 'mc_testing':
      return routes.testing.index.href()
    case 'pac':
      return routes.approvals.index.href()
    case 'newbuilding':
      return routes.newbuildings.index.href()
    case 'manual_support':
      return routes.msjobs.index.href()
  }
}

export function streamNewHref(jobType: JobType, query?: string): string {
  let base: string
  switch (jobType) {
    case 'survey':
      base = routes.surveys.new.href()
      break
    case 'audit':
      base = routes.audits.new.href()
      break
    case 'mc_testing':
      base = routes.testing.new.href()
      break
    case 'pac':
      base = routes.approvals.new.href()
      break
    case 'newbuilding':
      base = routes.newbuildings.new.href()
      break
    case 'manual_support':
      base = routes.msjobs.new.href()
      break
  }
  return query ? `${base}?${query}` : base
}

export function streamDetailHref(jobType: JobType | string, id: string, query?: string): string {
  let base: string
  switch (jobType) {
    case 'survey':
      base = routes.surveys.detail.href({ id })
      break
    case 'audit':
      base = routes.audits.detail.href({ id })
      break
    case 'mc_testing':
      base = routes.testing.detail.href({ id })
      break
    case 'pac':
      base = routes.approvals.detail.href({ id })
      break
    case 'newbuilding':
      base = routes.newbuildings.detail.href({ id })
      break
    case 'manual_support':
      base = routes.msjobs.detail.href({ id })
      break
    default:
      base = routes.jobs.detail.href({ id })
      break
  }
  return query ? `${base}?${query}` : base
}
