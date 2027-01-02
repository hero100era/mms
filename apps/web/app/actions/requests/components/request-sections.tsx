import type { Handle } from 'remix/component'
import { css } from 'remix/component'
import { routes } from '../../../routes.ts'
import { DocumentUploadWidget } from '../../public/document-upload-widget.tsx'
import {
  compactActionLinkStyle,
  countPillStyle,
  dataTableStyle,
  mutedNoteStyle,
  panelCardStyle,
  sectionHeaderRowStyle,
  sectionTitleStyle,
  tableCaptionStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdBoldStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'
import { formatUtcDateTime } from '../presenters.ts'
import type { DocumentVersionItem, SurveyRequestItem } from '../types.ts'

const detailsGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(20rem, 1fr))',
  gap: '1.15rem',
  marginBottom: '1.5rem',
})
const detailsCardStyle = css({
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line)',
  padding: '1.15rem 1.35rem',
  borderRadius: '10px',
})
const cardHeadingStyle = css({
  margin: '0 0 0.75rem',
  fontSize: '1.02rem',
  borderBottom: '1px solid var(--line)',
  paddingBottom: '0.45rem',
})
const cardParagraphStyle = css({ margin: '0 0 0.45rem', fontSize: '0.92rem' })
const tagsContainerStyle = css({ display: 'flex', flexWrap: 'wrap', gap: '0.35rem', marginTop: '0.4rem' })
const tagBadgeStyle = css({
  padding: '0.2rem 0.55rem',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  borderRadius: '6px',
  fontSize: '0.82rem',
})

export function RequestDetailsGrid(handle: Handle<{
  request: SurveyRequestItem
  scheduleHeading?: string
  scopeHeading?: string
  descriptionLabel?: string
}>) {
  return () => {
    let {
      request,
      scheduleHeading = 'Port & Attendance Schedule',
      scopeHeading = 'Scope & Contacts',
      descriptionLabel = 'Description:',
    } = handle.props

    return (
      <section aria-label="Request details" mix={detailsGridStyle}>
        <div mix={detailsCardStyle}>
          <h2 mix={cardHeadingStyle}>{scheduleHeading}</h2>
          <p mix={cardParagraphStyle}>
            <strong>Port:</strong> {request.port_name}, {request.port_country}{' '}
            {request.port_code ? `(${request.port_code})` : ''}
          </p>
          <p mix={cardParagraphStyle}>
            <strong>Arrival (ETA):</strong> {formatUtcDateTime(request.estimated_arrival)}
          </p>
          <p mix={cardParagraphStyle}>
            <strong>Departure (ETD):</strong> {formatUtcDateTime(request.estimated_departure)}
          </p>
          <p mix={cardParagraphStyle}>
            <strong>Assigned Station:</strong> {request.station_name}
          </p>
        </div>

        <div mix={detailsCardStyle}>
          <h2 mix={cardHeadingStyle}>{scopeHeading}</h2>
          <div mix={cardParagraphStyle}>
            <strong>Survey Types:</strong>
            <div mix={tagsContainerStyle}>
              {request.survey_types?.length > 0 ? (
                request.survey_types.map((st) => (
                  <span key={st} mix={tagBadgeStyle}>
                    {st}
                  </span>
                ))
              ) : (
                <span mix={mutedNoteStyle}>None specified</span>
              )}
            </div>
          </div>
          {request.scope_description ? (
            <p mix={cardParagraphStyle}>
              <strong>{descriptionLabel}</strong> {request.scope_description}
            </p>
          ) : null}
          {request.agent_contact && Object.keys(request.agent_contact).length > 0 ? (
            <p mix={cardParagraphStyle}>
              <strong>Port Agent:</strong> {request.agent_contact.name ?? ''} |{' '}
              {request.agent_contact.email ?? ''} | {request.agent_contact.phone ?? ''}
            </p>
          ) : null}
          {request.additional_emails && request.additional_emails.length > 0 ? (
            <p mix={cardParagraphStyle}>
              <strong>Additional Notification Emails:</strong>{' '}
              {request.additional_emails.join('; ')}
            </p>
          ) : null}
        </div>
      </section>
    )
  }
}

const REQUEST_DOC_TYPE_OPTIONS = [
  { value: 'supporting_docs', label: 'Supporting Document' },
  { value: 'drawings', label: 'Drawing / Plan' },
  { value: 'certificates', label: 'Existing Certificate' },
  { value: 'correspondence', label: 'Correspondence' },
]

export function RequestDocumentsPanel(handle: Handle<{
  versions: DocumentVersionItem[]
  headingId?: string
  emptyMessage?: string
  uploadConfig?: {
    csrf: string
    entityId: string
  } | null
}>) {
  return () => {
    let {
      versions,
      headingId = 'survey-docs-heading',
      emptyMessage = 'No documents attached to this survey request.',
      uploadConfig = null,
    } = handle.props

    return (
      <section mix={panelCardStyle}>
        <div mix={sectionHeaderRowStyle}>
          <h2 id={headingId} mix={sectionTitleStyle}>
            Attached Documents <span mix={countPillStyle}>{versions.length}</span>
          </h2>
        </div>
        {versions.length === 0 ? (
          <p mix={mutedNoteStyle}>{emptyMessage}</p>
        ) : (
          <div tabIndex={0} role="region" aria-labelledby={headingId} mix={tableRegionStyle}>
            <table mix={dataTableStyle}>
              <caption mix={tableCaptionStyle}>Attached supporting document revisions</caption>
              <thead mix={tableHeadStyle}>
                <tr>
                  <th scope="col" mix={tableThStyle}>File Name</th>
                  <th scope="col" mix={tableThStyle}>Revision</th>
                  <th scope="col" mix={tableThStyle}>Type</th>
                  <th scope="col" mix={tableThStyle}>Size</th>
                  <th scope="col" mix={tableThStyle}>Uploaded</th>
                  <th scope="col" mix={tableThStyle}>Action</th>
                </tr>
              </thead>
              <tbody>
                {versions.map((v) => (
                  <tr key={v.id} mix={tableTrStyle}>
                    <td mix={tableTdBoldStyle}>{v.file_name}</td>
                    <td mix={tableTdStyle}>r{v.revision_no}</td>
                    <td mix={tableTdStyle}>{v.mime_type}</td>
                    <td mix={tableTdStyle}>{(v.byte_size / 1024).toFixed(1)} KB</td>
                    <td mix={tableTdStyle}>{new Date(v.created_at).toLocaleDateString()}</td>
                    <td mix={tableTdStyle}>
                      <a
                        href={routes.uploads.documentDownload.href({
                          documentId: v.document_id,
                          versionId: v.id,
                        })}
                        download={v.file_name}
                        target="_blank"
                        rel="noopener noreferrer"
                        mix={compactActionLinkStyle}
                      >
                        Download
                      </a>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
        {uploadConfig ? (
          <DocumentUploadWidget
            csrf={uploadConfig.csrf}
            entityType="survey_request"
            entityId={uploadConfig.entityId}
            docTypeOptions={REQUEST_DOC_TYPE_OPTIONS}
            defaultDocType="supporting_docs"
            heading="Upload Supporting Document or Drawing"
            buttonLabel="Upload Document"
          />
        ) : null}
      </section>
    )
  }
}
