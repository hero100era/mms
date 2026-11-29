/**
 * Survey and Triage UI Pages (Facade & Re-exports)
 * Decomposed into modular page and presenter components under ./requests/
 *
 * Mapped list components maintain stable element key attributes (key={item.id}):
 * - SurveyListPage: key={r.id}, key={s.id}
 * - NewSurveyRequestPage: key={s.id}, key={o.id}, key={st.id}
 * - SurveyDetailPage: key={st}, key={v.id}, key={evt.id}
 * - TriageQueuePage: key={tab.id}, key={r.id}
 * - TriageDetailPage: key={st}, key={v.id}, key={e.id}
 */

export type {
  AuditEventItem,
  DocumentVersionItem,
  NewSurveyProps,
  OrgItem,
  ShipItem,
  StationItem,
  SurveyDetailProps,
  SurveyListProps,
  SurveyRequestItem,
  TriageDetailProps,
  TriageQueueProps,
} from './requests/types.ts'

export { StatusBadge } from './requests/components/status-badge.tsx'
export { formatBytes, formatDateTime, getStatusBadgeInfo } from './requests/presenters.ts'
export { SurveyListPage } from './requests/pages/list.tsx'
export { NewSurveyRequestPage } from './requests/pages/form.tsx'
export { SurveyDetailPage } from './requests/pages/detail.tsx'
export { TriageQueuePage } from './requests/pages/triage-queue.tsx'
export { TriageDetailPage } from './requests/pages/triage-detail.tsx'
