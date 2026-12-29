import { clientEntry, css, on, ref } from 'remix/component'
import type { Handle } from 'remix/component'

export interface SurveyLineEditDialogProps {
  dialogId: string
  action: string
  csrf: string
  surveyLineId: string
  expectedRowVersion?: number | null
  surveyAuditId?: string | null
  surveyCatalogId?: number | null
  returnTo?: string
  title: string
  subtitle: string
  executionStatus: string
  canPostpone: boolean
  postponementDate?: string | null
  isAutoAdvance: boolean
  windowFrom?: string | null
  advanceMode?: string | null
  amendedAnniversaryDate?: string | null
  advanceReason?: string | null
  isRenewal: boolean
  dispensationI14g: boolean
  approvedExtensionUntil?: string | null
  approvedExtensionBasisLabel?: string | null
  extendHref?: string | null
}

const triggerButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '32px',
  padding: '0.35rem 0.75rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontFamily: 'inherit',
  fontSize: '0.84rem',
  fontWeight: 600,
  whiteSpace: 'nowrap',
  cursor: 'pointer',
  '&:hover:not(:disabled)': { backgroundColor: 'var(--row-hover)' },
})

const dialogStyle = css({
  padding: 0,
  border: '1px solid var(--line)',
  borderRadius: '12px',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  width: 'min(38rem, calc(100vw - 2rem))',
  maxWidth: '100%',
  maxHeight: 'calc(100dvh - 2rem)',
  boxShadow: '0 20px 45px rgba(15, 23, 42, 0.28)',
  margin: 'auto',
  '&:modal': {
    overscrollBehavior: 'contain',
  },
  '&::backdrop': {
    backgroundColor: 'rgba(15, 23, 42, 0.45)',
    overflow: 'hidden',
    overscrollBehavior: 'contain',
  },
})

const dialogBodyStyle = css({
  padding: '1.25rem 1.4rem',
  overflowY: 'auto',
  maxHeight: 'calc(100dvh - 2rem)',
})

const dialogHeaderStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  justifyContent: 'space-between',
  gap: '1rem',
  paddingBlockEnd: '0.85rem',
  marginBlockEnd: '1rem',
  borderBlockEnd: '1px solid var(--line)',
})

const dialogTitleStyle = css({
  margin: 0,
  fontSize: '1.08rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const dialogSubtitleStyle = css({
  margin: '0.2rem 0 0',
  fontSize: '0.83rem',
  color: 'var(--muted)',
})

const closeButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  inlineSize: '32px',
  blockSize: '32px',
  borderRadius: '6px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '1rem',
  lineHeight: 1,
  cursor: 'pointer',
  flexShrink: 0,
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const stackedFormStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '1rem',
})

const formGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(14rem, 1fr))',
  gap: '0.9rem',
})

const fullRowStyle = css({
  gridColumn: '1 / -1',
})

const fieldLabelStyle = css({
  display: 'block',
  fontSize: '0.82rem',
  fontWeight: 600,
  marginBottom: '0.25rem',
  color: 'var(--ink)',
})

const inputStyle = css({
  width: '100%',
  minBlockSize: '40px',
  padding: '0.45rem 0.7rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.9rem',
  '&:focus-visible': {
    borderColor: 'var(--accent)',
    boxShadow: '0 0 0 3px var(--accent-soft)',
    outline: '2px solid transparent',
  },
})

const hintStyle = css({
  marginTop: '0.25rem',
  fontSize: '0.8rem',
  color: 'var(--muted)',
  lineHeight: 1.4,
})

const subSectionBoxStyle = css({
  padding: '0.85rem 1rem',
  borderRadius: '8px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const warnBadgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.18rem 0.55rem',
  borderRadius: '999px',
  fontSize: '0.76rem',
  fontWeight: 600,
  border: '1px solid var(--warn-line)',
  backgroundColor: 'var(--warn-bg)',
  color: 'var(--warn-ink)',
})

const subHeaderRowStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.45rem',
  marginBottom: '0.65rem',
})

const checkboxRowStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.5rem',
  fontSize: '0.86rem',
  lineHeight: 1.45,
})

const footerActionsStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.6rem',
  paddingBlockStart: '0.95rem',
  borderBlockStart: '1px solid var(--line)',
})

const primaryButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '38px',
  padding: '0.45rem 1rem',
  borderRadius: '7px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--accent)',
  color: 'var(--accent-ink)',
  fontFamily: 'inherit',
  fontSize: '0.88rem',
  fontWeight: 600,
  cursor: 'pointer',
  '&:hover:not(:disabled)': {
    backgroundColor: 'var(--accent-hover)',
    borderColor: 'var(--accent-hover)',
  },
})

const secondaryButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minBlockSize: '38px',
  padding: '0.45rem 0.95rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontFamily: 'inherit',
  fontSize: '0.88rem',
  fontWeight: 600,
  textDecoration: 'none',
  cursor: 'pointer',
  '&:hover:not(:disabled)': { backgroundColor: 'var(--row-hover)' },
})

function isPointerOutsideDialog(event: PointerEvent, dialog: HTMLDialogElement): boolean {
  let rect = dialog.getBoundingClientRect()
  return (
    event.clientX < rect.left ||
    event.clientX > rect.right ||
    event.clientY < rect.top ||
    event.clientY > rect.bottom
  )
}

export const SurveyLineEditDialog = clientEntry(
  import.meta.url,
  function SurveyLineEditDialog(handle: Handle<SurveyLineEditDialogProps>) {
    let dialogEl: HTMLDialogElement | null = null

    return () => {
      let {
        dialogId,
        action,
        csrf,
        surveyLineId,
        expectedRowVersion,
        surveyAuditId,
        surveyCatalogId,
        returnTo,
        title,
        subtitle,
        executionStatus,
        canPostpone,
        postponementDate,
        isAutoAdvance,
        windowFrom,
        advanceMode,
        amendedAnniversaryDate,
        advanceReason,
        isRenewal,
        dispensationI14g,
        approvedExtensionUntil,
        approvedExtensionBasisLabel,
        extendHref,
      } = handle.props

      let headingId = `${dialogId}-title`

      return (
        <>
          <button
            type="button"
            mix={[
              triggerButtonStyle,
              on('click', () => {
                dialogEl?.showModal()
              }),
            ]}
          >
            Edit
          </button>

          <dialog
            id={dialogId}
            aria-labelledby={headingId}
            {...({ closedby: 'any' } as Record<string, string>)}
            mix={[
              dialogStyle,
              ref((node: HTMLDialogElement, signal) => {
                dialogEl = node
                if ('closedBy' in HTMLDialogElement.prototype) return

                let pressedOutside = false
                node.addEventListener(
                  'pointerdown',
                  (event) => {
                    pressedOutside = isPointerOutsideDialog(event, node)
                  },
                  { signal },
                )
                node.addEventListener(
                  'pointerup',
                  (event) => {
                    if (pressedOutside && isPointerOutsideDialog(event, node)) {
                      node.close()
                    }
                    pressedOutside = false
                  },
                  { signal },
                )
              }),
            ]}
          >
            <div mix={dialogBodyStyle}>
              <div mix={dialogHeaderStyle}>
                <div>
                  <h2 id={headingId} mix={dialogTitleStyle}>
                    {title}
                  </h2>
                  <p mix={dialogSubtitleStyle}>{subtitle}</p>
                </div>
                <button
                  type="button"
                  aria-label="Close"
                  mix={[
                    closeButtonStyle,
                    on('click', () => {
                      dialogEl?.close()
                    }),
                  ]}
                >
                  &times;
                </button>
              </div>

              <form method="post" action={action} mix={stackedFormStyle}>
                <input type="hidden" name="_csrf" value={csrf} />
                <input type="hidden" name="survey_line_id" value={surveyLineId} />
                {expectedRowVersion != null ? (
                  <input type="hidden" name="expected_row_version" value={String(expectedRowVersion)} />
                ) : null}
                {surveyAuditId ? (
                  <input type="hidden" name="survey_audit_id" value={surveyAuditId} />
                ) : null}
                {surveyCatalogId ? (
                  <input type="hidden" name="survey_catalog_id" value={String(surveyCatalogId)} />
                ) : null}
                {returnTo ? <input type="hidden" name="return_to" value={returnTo} /> : null}

                <div mix={formGridStyle}>
                  <div>
                    <label htmlFor={`${dialogId}-status`} mix={fieldLabelStyle}>
                      Execution Status
                    </label>
                    <select
                      id={`${dialogId}-status`}
                      name="execution_status"
                      defaultValue={executionStatus || 'scheduled'}
                      autofocus
                      mix={inputStyle}
                    >
                      <option value="completed">Completed</option>
                      <option value="partial">Part-Held (Commenced)</option>
                      <option value="executing">Executing (In Progress)</option>
                      <option value="scheduled">Scheduled</option>
                      {canPostpone ? <option value="postponed">Postponed</option> : null}
                    </select>
                  </div>
                  {canPostpone ? (
                    <div>
                      <label htmlFor={`${dialogId}-postponed`} mix={fieldLabelStyle}>
                        Postponed Until Date
                      </label>
                      <input
                        id={`${dialogId}-postponed`}
                        name="postponement_date"
                        type="date"
                        defaultValue={postponementDate ?? ''}
                        mix={inputStyle}
                      />
                      <div mix={hintStyle}>
                        Required when status is Postponed (formal extension approval is required before release).
                      </div>
                    </div>
                  ) : null}
                </div>

                {isAutoAdvance ? (
                  <div mix={subSectionBoxStyle}>
                    <div mix={subHeaderRowStyle}>
                      <span mix={warnBadgeStyle}>Advance Survey (SOLAS Reg. I/14(h))</span>
                      <span mix={hintStyle}>
                        Detected before window ({windowFrom ?? 'early'}).
                      </span>
                    </div>
                    <div mix={formGridStyle}>
                      <div>
                        <label htmlFor={`${dialogId}-adv-mode`} mix={fieldLabelStyle}>
                          Advance Mode (SOLAS I/14(h))
                        </label>
                        <select
                          id={`${dialogId}-adv-mode`}
                          name="advance_mode"
                          defaultValue={advanceMode ?? ''}
                          mix={inputStyle}
                        >
                          <option value="">— Flag / Default Policy —</option>
                          <option value="keep_expiry_add_surveys">Keep Expiry &amp; Add Surveys — I/14(h)(iii)</option>
                          <option value="amend_expiry">Amend Certificate Expiry — I/14(h)(ii)</option>
                        </select>
                      </div>
                      <div>
                        <label htmlFor={`${dialogId}-anniv`} mix={fieldLabelStyle}>
                          Amended Anniversary Date
                        </label>
                        <input
                          id={`${dialogId}-anniv`}
                          name="amended_anniversary_date"
                          type="date"
                          defaultValue={amendedAnniversaryDate ?? ''}
                          mix={inputStyle}
                        />
                        <div mix={hintStyle}>Must be within 3 months after completion (SOLAS I/14(h)).</div>
                      </div>
                      <div mix={fullRowStyle}>
                        <label htmlFor={`${dialogId}-adv-reason`} mix={fieldLabelStyle}>
                          Advance Survey Reason
                        </label>
                        <input
                          id={`${dialogId}-adv-reason`}
                          name="advance_reason"
                          type="text"
                          defaultValue={advanceReason ?? ''}
                          placeholder="e.g. Dry-docking alignment or owner request prior to voyage"
                          mix={inputStyle}
                        />
                      </div>
                    </div>
                  </div>
                ) : null}

                {isRenewal ? (
                  <div>
                    <input type="hidden" name="dispensation_i_14_g" value="false" />
                    <label mix={checkboxRowStyle}>
                      <input
                        type="checkbox"
                        name="dispensation_i_14_g"
                        value="true"
                        defaultChecked={dispensationI14g}
                      />
                      <span>
                        <strong>SOLAS Reg. I/14(g) Administration Dispensation</strong> — allows 5-year renewal expiry from completion date instead of existing certificate expiry.
                      </span>
                    </label>
                  </div>
                ) : null}

                {approvedExtensionUntil ? (
                  <div mix={hintStyle}>
                    Approved Extension on Vessel Schedule: <strong>{approvedExtensionUntil}</strong>
                    {approvedExtensionBasisLabel ? ` (${approvedExtensionBasisLabel})` : ''}.
                  </div>
                ) : null}

                <div mix={footerActionsStyle}>
                  <button type="submit" mix={primaryButtonStyle}>
                    Save Changes
                  </button>
                  {extendHref ? (
                    <a href={extendHref} mix={secondaryButtonStyle}>
                      Grant Formal Extension
                    </a>
                  ) : null}
                  <button
                    type="button"
                    mix={[
                      secondaryButtonStyle,
                      on('click', () => {
                        dialogEl?.close()
                      }),
                    ]}
                  >
                    Cancel
                  </button>
                </div>
              </form>
            </div>
          </dialog>
        </>
      )
    }
  },
)
