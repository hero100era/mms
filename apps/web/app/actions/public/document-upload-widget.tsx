import type { Handle } from 'remix/component'
import { clientEntry, css, on, ref } from 'remix/component'

export interface DocumentUploadOption {
  value: string
  label: string
}

export interface RevisionAttachConfig {
  attachUrl: string
  draftSubmissions: Array<{ id: string; label: string }>
  defaultRevisionLabel?: string
  attachForDocTypes?: string[]
}

export interface StampedAttachRevisionOption {
  id: string
  documentId: string
  label: string
}

export interface StampedAttachConfig {
  attachUrl: string
  revisions: StampedAttachRevisionOption[]
  attachForDocTypes?: string[]
}

export interface DocumentUploadWidgetProps {
  csrf: string
  entityType: 'survey_request' | 'survey_job' | 'pa_document'
  entityId?: string
  entityOptions?: DocumentUploadOption[]
  entitySelectLabel?: string
  docTypeOptions: DocumentUploadOption[]
  defaultDocType?: string
  hideTitle?: boolean
  revisionAttach?: RevisionAttachConfig
  stampedAttach?: StampedAttachConfig
  heading?: string
  buttonLabel?: string
  accept?: string
  prepareUrl?: string
  finalizeUrl?: string
}

interface UploadSuccessResult {
  documentId: string
  versionId: string
  fileName: string
  byteSize: number
  scanStatus: string
  isQuarantined: boolean
  attachedRevisionLabel?: string
  attachedStampedLabel?: string
  attachWarning?: string
}

const widgetBoxStyle = css({
  marginTop: '1rem',
  padding: '0.95rem 1.1rem',
  borderRadius: '10px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.7rem',
})

const widgetHeaderStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'baseline',
  flexWrap: 'wrap',
  gap: '0.5rem',
})

const widgetTitleStyle = css({
  margin: 0,
  fontSize: '0.94rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const widgetHintStyle = css({
  fontSize: '0.78rem',
  color: 'var(--muted)',
})

const fieldGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(190px, 1fr))',
  gap: '0.65rem',
  alignItems: 'end',
})

const fieldGroupStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.25rem',
  minWidth: 0,
})

const fieldLabelStyle = css({
  fontSize: '0.78rem',
  fontWeight: 600,
  color: 'var(--muted)',
})

const controlInputStyle = css({
  width: '100%',
  minBlockSize: '36px',
  padding: '0.4rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.86rem',
})

const fileInputStyle = css({
  width: '100%',
  minBlockSize: '36px',
  padding: '0.32rem 0.5rem',
  borderRadius: '7px',
  border: '1px dashed var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.84rem',
})

const actionRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  flexWrap: 'wrap',
  gap: '0.65rem',
})

const uploadButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '36px',
  padding: '0.45rem 0.95rem',
  borderRadius: '7px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--accent)',
  color: 'var(--accent-contrast, #ffffff)',
  fontSize: '0.86rem',
  fontWeight: 600,
  cursor: 'pointer',
  '&:disabled': {
    opacity: 0.55,
    cursor: 'not-allowed',
  },
})

const secondaryButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '30px',
  padding: '0.28rem 0.7rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.8rem',
  fontWeight: 600,
  textDecoration: 'none',
  cursor: 'pointer',
})

const statusBannerInfoStyle = css({
  padding: '0.6rem 0.85rem',
  borderRadius: '7px',
  border: '1px solid var(--info-line)',
  backgroundColor: 'var(--info-bg)',
  color: 'var(--info-ink)',
  fontSize: '0.84rem',
})

const statusBannerSuccessStyle = css({
  padding: '0.65rem 0.85rem',
  borderRadius: '7px',
  border: '1px solid var(--success-line)',
  backgroundColor: 'var(--success-bg)',
  color: 'var(--success-ink)',
  fontSize: '0.84rem',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  flexWrap: 'wrap',
  gap: '0.6rem',
})

const statusBannerWarnStyle = css({
  padding: '0.65rem 0.85rem',
  borderRadius: '7px',
  border: '1px solid var(--warn-line)',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
  fontSize: '0.84rem',
})

const statusBannerErrorStyle = css({
  padding: '0.65rem 0.85rem',
  borderRadius: '7px',
  border: '1px solid var(--danger-line)',
  backgroundColor: 'var(--danger-bg)',
  color: 'var(--danger-ink)',
  fontSize: '0.84rem',
})

const fileMetaStyle = css({
  fontSize: '0.8rem',
  color: 'var(--muted)',
})

function formatFileSize(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes < 0) return '0 B'
  if (bytes < 1024) return `${bytes} B`
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`
  return `${(bytes / (1024 * 1024)).toFixed(2)} MB`
}

function defaultTitleFromFileName(fileName: string): string {
  let trimmed = fileName.trim()
  let lastDot = trimmed.lastIndexOf('.')
  if (lastDot > 0) return trimmed.slice(0, lastDot)
  return trimmed || 'Uploaded Document'
}

async function extractErrorMessage(response: Response, fallback: string): Promise<string> {
  try {
    let text = await response.text()
    if (!text) return `${fallback} (HTTP ${response.status})`
    try {
      let json = JSON.parse(text)
      let msg = json?.detail || json?.error || json?.message
      if (typeof msg === 'string' && msg.trim()) return msg.trim()
    } catch {
      // Non-JSON body (e.g., Azure XML error or plain text)
    }
    return `${fallback} (HTTP ${response.status})`
  } catch {
    return `${fallback} (HTTP ${response.status})`
  }
}

export const DocumentUploadWidget = clientEntry(
  import.meta.url,
  function DocumentUploadWidget(handle: Handle<DocumentUploadWidgetProps>) {
    let selectedFile: File | null = null
    let selectedEntityId = ''
    let selectedDocType = ''
    let titleInput = ''
    let revisionLabelInput = ''
    let selectedSubmissionId = ''
    let createdDraftSubmissions: Array<{ id: string; label: string }> = []
    let selectedStampedRevisionId = ''
    let initialized = false
    let uploading = false
    let statusMessage = ''
    let errorMessage = ''
    let successResult: UploadSuccessResult | null = null
    let fileInputEl: HTMLInputElement | null = null

    async function startUpload(props: DocumentUploadWidgetProps) {
      let targetEntityId = props.entityOptions?.length ? selectedEntityId : (props.entityId ?? '')
      let docType = selectedDocType || props.defaultDocType || props.docTypeOptions[0]?.value || 'supporting_docs'

      if (!targetEntityId) {
        errorMessage = 'Please select a target document before uploading.'
        handle.update()
        return
      }
      if (!selectedFile) {
        errorMessage = 'Please choose a file to upload.'
        handle.update()
        return
      }

      let revCfg = props.revisionAttach
      let attachTypes = revCfg?.attachForDocTypes ?? ['drawings']
      let shouldAttachRevision = Boolean(
        revCfg && attachTypes.includes(docType) && selectedSubmissionId !== '__none__',
      )
      let revLabel = revisionLabelInput.trim()
      if (shouldAttachRevision && !/^[A-Za-z0-9][A-Za-z0-9._-]{0,9}$/.test(revLabel)) {
        errorMessage = 'Revision label must be 1–10 alphanumeric characters (e.g. 0, A, B, 1.0).'
        handle.update()
        return
      }

      let stampedCfg = props.stampedAttach
      let stampedTypes = stampedCfg?.attachForDocTypes ?? ['approved_drawings']
      let shouldAttachStamped = Boolean(stampedCfg && stampedTypes.includes(docType))
      let matchingStampedRevs = stampedCfg
        ? stampedCfg.revisions.filter((r) => r.documentId === targetEntityId)
        : []
      let targetStampedRev =
        matchingStampedRevs.find((r) => r.id === selectedStampedRevisionId) ?? matchingStampedRevs[0] ?? null
      if (shouldAttachStamped && !targetStampedRev) {
        errorMessage = 'No active drawing revision found for this document. Upload a Drawing / Plan revision first.'
        handle.update()
        return
      }

      let file = selectedFile
      let selectedEntityLabel =
        props.entityOptions?.find((o) => o.value === targetEntityId)?.label ?? ''
      let title = props.hideTitle
        ? selectedEntityLabel || defaultTitleFromFileName(file.name)
        : titleInput.trim() || defaultTitleFromFileName(file.name)
      let prepareUrl = props.prepareUrl ?? '/api/uploads/prepare'
      let finalizeUrl = props.finalizeUrl ?? '/api/uploads/finalize'
      let totalSteps = shouldAttachRevision || shouldAttachStamped ? 4 : 3

      uploading = true
      errorMessage = ''
      successResult = null
      statusMessage = `1/${totalSteps} Preparing secure upload slot...`
      handle.update()

      try {
        // Step 1: Prepare upload slot & SAS/quarantine URL
        let prepareForm = new FormData()
        prepareForm.set('_csrf', props.csrf)
        prepareForm.set('entityType', props.entityType)
        prepareForm.set('entityId', targetEntityId)
        prepareForm.set('docType', docType)
        prepareForm.set('fileName', file.name)

        let prepareRes = await fetch(prepareUrl, {
          method: 'POST',
          body: prepareForm,
          credentials: 'same-origin',
        })
        if (!prepareRes.ok) {
          throw new Error(await extractErrorMessage(prepareRes, 'Failed to prepare upload'))
        }
        let prep = (await prepareRes.json()) as {
          uploadId: string
          uploadUrl: string
          quarantinePath: string
          maxBytes?: number
        }

        if (prep.maxBytes && file.size > prep.maxBytes) {
          throw new Error(
            `File exceeds the maximum allowed size (${formatFileSize(prep.maxBytes)}).`,
          )
        }

        // Step 2: Upload raw bytes to quarantine (Azure Blob / Azurite SAS or local quarantine endpoint)
        statusMessage = `2/${totalSteps} Uploading file to quarantine storage...`
        handle.update()

        let resolvedUploadUrl = new URL(prep.uploadUrl, window.location.origin)
        let isCrossOrigin = resolvedUploadUrl.origin !== window.location.origin
        let putHeaders: Record<string, string> = {
          'Content-Type': file.type || 'application/octet-stream',
        }
        if (isCrossOrigin) {
          putHeaders['x-ms-blob-type'] = 'BlockBlob'
        }

        let putRes = await fetch(resolvedUploadUrl.toString(), {
          method: 'PUT',
          headers: putHeaders,
          body: file,
          credentials: isCrossOrigin ? 'omit' : 'same-origin',
        })
        if (!putRes.ok) {
          throw new Error(await extractErrorMessage(putRes, 'Failed to upload file bytes to storage'))
        }

        // Step 3: Finalize, scan & promote to clean container
        statusMessage = `3/${totalSteps} Scanning and promoting document...`
        handle.update()

        let finalizeForm = new FormData()
        finalizeForm.set('_csrf', props.csrf)
        finalizeForm.set('uploadId', prep.uploadId)
        finalizeForm.set('quarantinePath', prep.quarantinePath)
        finalizeForm.set('entityType', props.entityType)
        finalizeForm.set('entityId', targetEntityId)
        finalizeForm.set('docType', docType)
        finalizeForm.set('title', title)
        finalizeForm.set('fileName', file.name)

        let finalizeRes = await fetch(finalizeUrl, {
          method: 'POST',
          body: finalizeForm,
          credentials: 'same-origin',
        })
        if (!finalizeRes.ok) {
          throw new Error(await extractErrorMessage(finalizeRes, 'Document scan or finalization failed'))
        }

        let fin = (await finalizeRes.json()) as {
          documentId: string
          versionId: string
          byteSize?: number
          scanStatus?: string
          isQuarantined?: boolean
        }

        let attachedRevisionLabel: string | undefined
        let attachedStampedLabel: string | undefined
        let attachWarning: string | undefined
        if (shouldAttachRevision && revCfg) {
          statusMessage = `4/${totalSteps} Attaching Rev ${revLabel} to transmittal...`
          handle.update()
          let attachForm = new FormData()
          attachForm.set('_csrf', props.csrf)
          attachForm.set('document_id', targetEntityId)
          attachForm.set('submission_id', selectedSubmissionId || '__new__')
          attachForm.set('revision_label', revLabel)
          attachForm.set('core_version_id', fin.versionId)

          let attachRes = await fetch(revCfg.attachUrl, {
            method: 'POST',
            headers: { Accept: 'application/json' },
            body: attachForm,
            credentials: 'same-origin',
          })
          if (attachRes.ok) {
            attachedRevisionLabel = revLabel
            try {
              let attachData = (await attachRes.json()) as {
                submissionId?: string
                submissionLabel?: string
              }
              if (attachData?.submissionId) {
                let exists =
                  revCfg.draftSubmissions.some((s) => s.id === attachData.submissionId) ||
                  createdDraftSubmissions.some((s) => s.id === attachData.submissionId)
                if (!exists) {
                  createdDraftSubmissions = [
                    {
                      id: attachData.submissionId,
                      label: attachData.submissionLabel || 'Draft transmittal (draft)',
                    },
                    ...createdDraftSubmissions,
                  ]
                }
                selectedSubmissionId = attachData.submissionId
              }
            } catch {
              // Ignore non-JSON response; keep current selection
            }
          } else {
            attachWarning = await extractErrorMessage(
              attachRes,
              'File uploaded, but attaching it as a formal revision failed',
            )
          }
        } else if (shouldAttachStamped && stampedCfg && targetStampedRev) {
          statusMessage = `4/${totalSteps} Attaching stamped drawing to ${targetStampedRev.label}...`
          handle.update()
          let attachForm = new FormData()
          attachForm.set('_csrf', props.csrf)
          attachForm.set('revision_id', targetStampedRev.id)
          attachForm.set('stamped_core_version_id', fin.versionId)

          let attachRes = await fetch(stampedCfg.attachUrl, {
            method: 'POST',
            headers: { Accept: 'application/json' },
            body: attachForm,
            credentials: 'same-origin',
          })
          if (attachRes.ok) {
            attachedStampedLabel = targetStampedRev.label
          } else {
            attachWarning = await extractErrorMessage(
              attachRes,
              'File uploaded, but attaching it as the stamped drawing failed',
            )
          }
        }

        successResult = {
          documentId: fin.documentId,
          versionId: fin.versionId,
          fileName: file.name,
          byteSize: fin.byteSize ?? file.size,
          scanStatus: fin.scanStatus ?? 'clean',
          isQuarantined: Boolean(fin.isQuarantined),
          attachedRevisionLabel,
          attachedStampedLabel,
          attachWarning,
        }
        selectedFile = null
        titleInput = ''
        if (fileInputEl) fileInputEl.value = ''
        statusMessage = ''
      } catch (err) {
        statusMessage = ''
        errorMessage = err instanceof Error ? err.message : 'Unexpected upload error'
      } finally {
        uploading = false
        handle.update()
      }
    }

    return () => {
      let props = handle.props
      if (!initialized) {
        initialized = true
        selectedEntityId = props.entityOptions?.[0]?.value ?? props.entityId ?? ''
        selectedDocType = props.defaultDocType ?? props.docTypeOptions[0]?.value ?? 'supporting_docs'
        revisionLabelInput = props.revisionAttach?.defaultRevisionLabel ?? 'A'
        selectedSubmissionId = props.revisionAttach?.draftSubmissions?.[0]?.id ?? '__new__'
      }

      let hasEntitySelector = Boolean(props.entityOptions && props.entityOptions.length > 0)
      let hasDocTypeSelector = props.docTypeOptions.length > 1
      let revCfg = props.revisionAttach
      let attachTypes = revCfg?.attachForDocTypes ?? ['drawings']
      let showRevisionFields = Boolean(revCfg && attachTypes.includes(selectedDocType))
      let allDraftSubmissions: Array<{ id: string; label: string }> = []
      if (revCfg) {
        let seenSubmissionIds = new Set<string>()
        for (let s of createdDraftSubmissions) {
          if (!seenSubmissionIds.has(s.id)) {
            seenSubmissionIds.add(s.id)
            allDraftSubmissions.push(s)
          }
        }
        for (let s of revCfg.draftSubmissions) {
          if (!seenSubmissionIds.has(s.id)) {
            seenSubmissionIds.add(s.id)
            allDraftSubmissions.push(s)
          }
        }
      }
      let stampedCfg = props.stampedAttach
      let stampedTypes = stampedCfg?.attachForDocTypes ?? ['approved_drawings']
      let showStampedFields = Boolean(stampedCfg && stampedTypes.includes(selectedDocType))
      let currentTargetEntityId = hasEntitySelector ? selectedEntityId : (props.entityId ?? '')
      let matchingStampedRevs = stampedCfg
        ? stampedCfg.revisions.filter((r) => r.documentId === currentTargetEntityId)
        : []
      if (
        showStampedFields &&
        matchingStampedRevs.length > 0 &&
        !matchingStampedRevs.some((r) => r.id === selectedStampedRevisionId)
      ) {
        selectedStampedRevisionId = matchingStampedRevs[0].id
      }
      let canSubmit =
        !uploading &&
        Boolean(selectedFile) &&
        Boolean(currentTargetEntityId) &&
        (!showStampedFields || matchingStampedRevs.length > 0)

      return (
        <div mix={[widgetBoxStyle]}>
          <div mix={[widgetHeaderStyle]}>
            <h3 mix={[widgetTitleStyle]}>{props.heading ?? 'Upload Document'}</h3>
            <span mix={[widgetHintStyle]}>PDF, PNG, JPEG, Office, or CAD drawings · Scanned before release</span>
          </div>

          <div mix={[fieldGridStyle]}>
            {hasEntitySelector ? (
              <div mix={[fieldGroupStyle]}>
                <label mix={[fieldLabelStyle]}>{props.entitySelectLabel ?? 'Target Document'}</label>
                <select
                  value={selectedEntityId}
                  disabled={uploading}
                  mix={[
                    controlInputStyle,
                    on('change', (e) => {
                      selectedEntityId = (e.currentTarget as HTMLSelectElement).value
                      handle.update()
                    }),
                  ]}
                >
                  {props.entityOptions!.map((opt) => (
                    <option key={opt.value} value={opt.value} selected={opt.value === selectedEntityId}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>
            ) : null}

            {hasDocTypeSelector ? (
              <div mix={[fieldGroupStyle]}>
                <label mix={[fieldLabelStyle]}>Document Category</label>
                <select
                  value={selectedDocType}
                  disabled={uploading}
                  mix={[
                    controlInputStyle,
                    on('change', (e) => {
                      selectedDocType = (e.currentTarget as HTMLSelectElement).value
                      handle.update()
                    }),
                  ]}
                >
                  {props.docTypeOptions.map((opt) => (
                    <option key={opt.value} value={opt.value} selected={opt.value === selectedDocType}>
                      {opt.label}
                    </option>
                  ))}
                </select>
              </div>
            ) : null}

            {!props.hideTitle ? (
              <div mix={[fieldGroupStyle]}>
                <label mix={[fieldLabelStyle]}>Document Title (optional)</label>
                <input
                  type="text"
                  value={titleInput}
                  placeholder="Defaults to file name"
                  disabled={uploading}
                  mix={[
                    controlInputStyle,
                    on('input', (e) => {
                      let el = e.currentTarget
                      if (el instanceof HTMLInputElement) {
                        titleInput = el.value
                        handle.update()
                      }
                    }),
                  ]}
                />
              </div>
            ) : null}

            {showRevisionFields && revCfg ? (
              <div mix={[fieldGroupStyle]}>
                <label mix={[fieldLabelStyle]}>Revision Label</label>
                <input
                  type="text"
                  value={revisionLabelInput}
                  placeholder="e.g. 0, A, B, 1"
                  disabled={uploading || selectedSubmissionId === '__none__'}
                  mix={[
                    controlInputStyle,
                    on('input', (e) => {
                      let el = e.currentTarget
                      if (el instanceof HTMLInputElement) {
                        revisionLabelInput = el.value
                        handle.update()
                      }
                    }),
                  ]}
                />
              </div>
            ) : null}

            {showRevisionFields && revCfg ? (
              <div mix={[fieldGroupStyle]}>
                <label mix={[fieldLabelStyle]}>Draft Transmittal</label>
                <select
                  value={selectedSubmissionId}
                  disabled={uploading}
                  mix={[
                    controlInputStyle,
                    on('change', (e) => {
                      selectedSubmissionId = (e.currentTarget as HTMLSelectElement).value
                      handle.update()
                    }),
                  ]}
                >
                  {allDraftSubmissions.map((s) => (
                    <option key={s.id} value={s.id} selected={s.id === selectedSubmissionId}>
                      {s.label}
                    </option>
                  ))}
                  <option value="__new__" selected={selectedSubmissionId === '__new__'}>
                    + Create new draft transmittal
                  </option>
                  <option value="__none__" selected={selectedSubmissionId === '__none__'}>
                    Do not attach to transmittal (file only)
                  </option>
                </select>
              </div>
            ) : null}

            {showStampedFields && stampedCfg ? (
              <div mix={[fieldGroupStyle]}>
                <label mix={[fieldLabelStyle]}>Target Drawing Revision</label>
                {matchingStampedRevs.length > 0 ? (
                  <select
                    value={selectedStampedRevisionId}
                    disabled={uploading}
                    mix={[
                      controlInputStyle,
                      on('change', (e) => {
                        selectedStampedRevisionId = (e.currentTarget as HTMLSelectElement).value
                        handle.update()
                      }),
                    ]}
                  >
                    {matchingStampedRevs.map((r) => (
                      <option key={r.id} value={r.id} selected={r.id === selectedStampedRevisionId}>
                        {r.label}
                      </option>
                    ))}
                  </select>
                ) : (
                  <span mix={[widgetHintStyle]}>
                    No active revisions for this drawing yet — upload a Drawing / Plan revision first.
                  </span>
                )}
              </div>
            ) : null}

            <div mix={[fieldGroupStyle]}>
              <label mix={[fieldLabelStyle]}>Select File</label>
              <input
                type="file"
                accept={props.accept ?? '.pdf,.png,.jpg,.jpeg,.gif,.webp,.docx,.xlsx,.txt,.csv,.dwg,.dxf'}
                disabled={uploading}
                mix={[
                  fileInputStyle,
                  ref((node) => {
                    fileInputEl = node instanceof HTMLInputElement ? node : null
                  }),
                  on('change', (e) => {
                    let input = e.currentTarget as HTMLInputElement
                    selectedFile = input.files?.[0] ?? null
                    errorMessage = ''
                    handle.update()
                  }),
                ]}
              />
            </div>
          </div>

          <div mix={[actionRowStyle]}>
            <button
              type="button"
              disabled={!canSubmit}
              mix={[
                uploadButtonStyle,
                on('click', () => {
                  void startUpload(props)
                }),
              ]}
            >
              {uploading ? 'Uploading...' : (props.buttonLabel ?? 'Upload File')}
            </button>

            {selectedFile ? (
              <span mix={[fileMetaStyle]}>
                Selected: <strong>{selectedFile.name}</strong> ({formatFileSize(selectedFile.size)})
              </span>
            ) : null}
          </div>

          {statusMessage ? (
            <div role="status" mix={[statusBannerInfoStyle]}>
              {statusMessage}
            </div>
          ) : null}

          {errorMessage ? (
            <div role="alert" mix={[statusBannerErrorStyle]}>
              {errorMessage}
            </div>
          ) : null}

          {successResult ? (
            successResult.isQuarantined ? (
              <div role="status" mix={[statusBannerWarnStyle]}>
                Uploaded <strong>{successResult.fileName}</strong> ({formatFileSize(successResult.byteSize)}), status:{' '}
                <strong>{successResult.scanStatus}</strong>. Download will unlock once scanning completes.
              </div>
            ) : (
              <div role="status" mix={[statusBannerSuccessStyle]}>
                <span>
                  Uploaded <strong>{successResult.fileName}</strong> ({formatFileSize(successResult.byteSize)})
                  {successResult.attachedRevisionLabel ? (
                    <>
                      {' '}
                      · Attached as <strong>Rev {successResult.attachedRevisionLabel}</strong>
                    </>
                  ) : null}
                  {successResult.attachedStampedLabel ? (
                    <>
                      {' '}
                      · Stamped drawing attached to <strong>{successResult.attachedStampedLabel}</strong>
                    </>
                  ) : null}
                  {' '}· Scan: <strong>{successResult.scanStatus}</strong>
                  {successResult.attachWarning ? (
                    <>
                      {' '}· <em>Note: {successResult.attachWarning}</em>
                    </>
                  ) : null}
                </span>
                <span mix={[actionRowStyle]}>
                  <a
                    href={`/documents/${encodeURIComponent(successResult.documentId)}/versions/${encodeURIComponent(successResult.versionId)}/download`}
                    download={successResult.fileName}
                    target="_blank"
                    rel="noopener noreferrer"
                    mix={[secondaryButtonStyle]}
                  >
                    Download
                  </a>
                  <button
                    type="button"
                    mix={[
                      secondaryButtonStyle,
                      on('click', () => {
                        window.location.reload()
                      }),
                    ]}
                  >
                    Refresh List
                  </button>
                </span>
              </div>
            )
          ) : null}
        </div>
      )
    }
  },
)
