import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { routes } from '../../../routes.ts'
import { BrandMark } from '../../components/brand-mark.tsx'
import { FrontIcon } from '../../components/front-icons.tsx'
import { Document } from '../../document.tsx'
import {
  alertBannerStyle,
  badgeToneStyles,
  dataTableStyle,
  fieldGroupStyle,
  fieldLabelStyle,
  inputFieldStyle,
  monoTextStyle,
  pageShellStyle,
  panelCardStyle,
  primaryLinkButtonStyle,
  sectionTitleStyle,
  successBannerStyle,
  tableHeadStyle,
  tableRegionStyle,
  tableTdStyle,
  tableThStyle,
  tableTrStyle,
} from '../../theme.ts'

export interface PublicVerifyResult {
  found: boolean
  utn?: string
  certificateNo?: number
  version?: number
  status?: string
  statusLabel?: string
  isValid?: boolean
  certCode?: string
  certTypeName?: string
  validityType?: string
  validityTypeName?: string
  issuingSocietyCode?: string
  shipName?: string | null
  imoNumber?: string | null
  flagCode?: string | null
  flagName?: string | null
  issueDate?: string
  expiryDate?: string | null
  extendedDate?: string | null
  placeOfIssue?: string | null
  pdfSha256?: string | null
  signedAt?: string | null
  signerSubject?: string | null
  signatureLevel?: string | null
  supersededByUtn?: string | null
  endorsements?: Array<{
    kind: string
    anniversaryIndex: number | null
    endorsedDate: string
    placeEndorsed: string | null
  }>
}

export interface VerifyPageProps {
  utnQuery: string
  imoQuery: string
  result: PublicVerifyResult | null
  error?: string | null
}

export function VerifyCertificatePage(handle: Handle<VerifyPageProps>) {
  return () => {
    let { utnQuery, imoQuery, result, error } = handle.props

    return (
      <Document title="Verify Electronic Certificate · IMO FAL.5/Circ.39/Rev.2 · MMS">
        <main mix={[pageShellStyle, verifyContainerStyle]}>
          <header mix={topBarStyle}>
            <BrandMark href={routes.session.home.href()} size="md" showSubtitle />
            <nav aria-label="Primary" mix={topNavStyle}>
              <a href={routes.session.home.href()} mix={topLinkStyle}>
                <FrontIcon name="arrow-left" size={16} />
                <span>Home</span>
              </a>
              <a href={routes.session.login.href()} mix={primaryLinkButtonStyle}>
                Sign in
              </a>
            </nav>
          </header>

          <section aria-labelledby="verify-title" mix={verifyHeroStyle}>
            <span mix={eyebrowPillStyle}>
              <FrontIcon name="shield" size={14} />
              <span>IMO FAL.5/Circ.39/Rev.2 Electronic Certificate Verification</span>
            </span>
            <h1 id="verify-title" mix={titleStyle}>Verify Electronic Certificate</h1>
            <p mix={subtitleStyle}>
              Enter the Unique Tracking Number (UTN) printed on the certificate or scan the QR code
              to verify authenticity, validity status, endorsements, and digital signature
              integrity.
            </p>
          </section>

          <section aria-label="Certificate lookup" mix={panelCardStyle}>
            <form method="get" action={routes.verify.index.href()} mix={searchFormStyle}>
              <div mix={[fieldGroupStyle, noMarginBottomStyle]}>
                <label htmlFor="verify-utn" mix={fieldLabelStyle}>
                  Unique Tracking Number (UTN) *
                </label>
                <input
                  id="verify-utn"
                  name="utn"
                  type="text"
                  required
                  maxLength={64}
                  autoCorrect="off"
                  autoCapitalize="characters"
                  spellCheck={false}
                  enterKeyHint="next"
                  defaultValue={utnQuery}
                  placeholder="e.g. MMS-2026-A1B2C3D4"
                  mix={inputFieldStyle}
                />
              </div>

              <div mix={[fieldGroupStyle, noMarginBottomStyle]}>
                <label htmlFor="verify-imo" mix={fieldLabelStyle}>
                  IMO Number (optional)
                </label>
                <input
                  id="verify-imo"
                  name="imo"
                  type="text"
                  inputMode="numeric"
                  maxLength={12}
                  enterKeyHint="search"
                  defaultValue={imoQuery}
                  placeholder="e.g. 9876543"
                  mix={inputFieldStyle}
                />
              </div>

              <button type="submit" mix={submitButtonStyle}>
                <FrontIcon name="search" size={16} />
                <span>Verify Certificate</span>
              </button>
            </form>
          </section>

          {error ? (
            <div role="alert" mix={[alertBannerStyle, bannerRowIconStyle, resultGapStyle]}>
              <FrontIcon name="alert-circle" size={18} />
              <span>{error}</span>
            </div>
          ) : null}

          {result ? (
            <section mix={[panelCardStyle, resultGapStyle]}>
              {!result.found ? (
                <div role="status" mix={[alertBannerStyle, bannerRowIconStyle, noMarginBottomStyle]}>
                  <FrontIcon name="alert-circle" size={18} />
                  <div>
                    <strong>Certificate not found.</strong> No electronic certificate matches UTN{' '}
                    <span mix={monoTextStyle}>{utnQuery}</span>
                    {imoQuery ? ` and IMO ${imoQuery}` : ''}. Please check the tracking number and try
                    again.
                  </div>
                </div>
              ) : (
                <>
                  <div
                    mix={result.isValid ? successBannerStyle : alertBannerStyle}
                  >
                    <div mix={bannerRowStyle}>
                      <div mix={bannerTitleGroupStyle}>
                        <FrontIcon
                          name={result.isValid ? 'check-circle' : 'alert-circle'}
                          size={20}
                        />
                        <div>
                          <strong>
                            {result.isValid
                              ? 'AUTHENTIC & VALID ELECTRONIC CERTIFICATE'
                              : `CERTIFICATE STATUS: ${(result.statusLabel ?? result.status ?? 'INVALID').toUpperCase()}`}
                          </strong>
                          <div mix={tinyTextStyle}>
                            UTN <span mix={monoTextStyle}>{result.utn}</span> · Certificate No.{' '}
                            {result.certificateNo} (Rev {result.version ?? 1})
                          </div>
                        </div>
                      </div>
                      <span mix={result.isValid ? badgeToneStyles.success : badgeToneStyles.danger}>
                        {result.statusLabel ?? result.status}
                      </span>
                    </div>
                    {result.supersededByUtn ? (
                      <div mix={supersededLineStyle}>
                        This certificate has been superseded by UTN{' '}
                        <a href={routes.verify.lookup.href({ utn: result.supersededByUtn })}>
                          {result.supersededByUtn}
                        </a>
                        .
                      </div>
                    ) : null}
                  </div>

                  <h2 mix={[sectionTitleStyle, sectionGapStyle]}>Certificate Particulars</h2>
                  <dl mix={detailsGridStyle}>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Certificate Type</dt>
                      <dd mix={ddStyle}>
                        {result.certTypeName} ({result.certCode})
                      </dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Validity Type</dt>
                      <dd mix={ddStyle}>
                        {result.validityTypeName} ({result.validityType})
                      </dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Ship Name</dt>
                      <dd mix={ddStyle}>{result.shipName || '—'}</dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>IMO Number</dt>
                      <dd mix={[ddStyle, monoTextStyle]}>{result.imoNumber || '—'}</dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Flag Administration</dt>
                      <dd mix={ddStyle}>
                        {result.flagName || result.flagCode || '—'}
                      </dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Issuing Organization</dt>
                      <dd mix={ddStyle}>{result.issuingSocietyCode || 'MMS'}</dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Date of Issue</dt>
                      <dd mix={ddStyle}>{result.issueDate || '—'}</dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Expiry / Extended Date</dt>
                      <dd mix={ddStyle}>
                        {result.extendedDate
                          ? `${result.extendedDate} (extended from ${result.expiryDate ?? '—'})`
                          : result.expiryDate || '—'}
                      </dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Place of Issue</dt>
                      <dd mix={ddStyle}>{result.placeOfIssue || '—'}</dd>
                    </div>
                  </dl>

                  <h2 mix={[sectionTitleStyle, sectionGapStyle]}>Digital Integrity &amp; PAdES Signature</h2>
                  <dl mix={detailsGridStyle}>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Signature Level</dt>
                      <dd mix={ddStyle}>
                        <span
                          mix={
                            result.signatureLevel && result.signatureLevel !== 'unsigned'
                              ? badgeToneStyles.success
                              : badgeToneStyles.neutral
                          }
                        >
                          {result.signatureLevel && result.signatureLevel !== 'unsigned'
                            ? `PAdES (${result.signatureLevel})`
                            : 'Unsigned'}
                        </span>
                      </dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Signer</dt>
                      <dd mix={ddStyle}>{result.signerSubject || '—'}</dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>Signed Timestamp (UTC)</dt>
                      <dd mix={ddStyle}>{result.signedAt || '—'}</dd>
                    </div>
                    <div mix={detailCellStyle}>
                      <dt mix={dtStyle}>PDF SHA-256 Digest</dt>
                      <dd mix={[ddStyle, monoTextStyle, wrapBreakStyle]}>
                        {result.pdfSha256 || '—'}
                      </dd>
                    </div>
                  </dl>

                  {result.endorsements && result.endorsements.length > 0 ? (
                    <>
                      <h2 mix={[sectionTitleStyle, sectionGapStyle]}>Recorded Endorsements</h2>
                      <div mix={[tableRegionStyle, tableGapStyle]}>
                        <table mix={dataTableStyle}>
                          <thead mix={tableHeadStyle}>
                            <tr>
                              <th mix={tableThStyle}>Kind</th>
                              <th mix={tableThStyle}>Anniversary</th>
                              <th mix={tableThStyle}>Endorsed Date</th>
                              <th mix={tableThStyle}>Place</th>
                            </tr>
                          </thead>
                          <tbody>
                            {result.endorsements.map((e, i) => (
                              <tr key={`${e.kind}-${e.endorsedDate}-${i}`} mix={tableTrStyle}>
                                <td mix={tableTdStyle}>{e.kind}</td>
                                <td mix={tableTdStyle}>{e.anniversaryIndex ?? '—'}</td>
                                <td mix={tableTdStyle}>{e.endorsedDate}</td>
                                <td mix={tableTdStyle}>{e.placeEndorsed || '—'}</td>
                              </tr>
                            ))}
                          </tbody>
                        </table>
                      </div>
                    </>
                  ) : null}
                </>
              )}
            </section>
          ) : null}
        </main>
      </Document>
    )
  }
}

const verifyContainerStyle = css({
  maxWidth: '60rem',
})

const topBarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem 1.25rem',
  paddingBlockEnd: '1rem',
  marginBlockEnd: '1.35rem',
  borderBlockEnd: '1px solid var(--line)',
})

const topNavStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  alignItems: 'center',
  gap: '0.5rem 0.65rem',
})

const topLinkStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.35rem',
  minBlockSize: '36px',
  padding: '0.35rem 0.7rem',
  borderRadius: '8px',
  textDecoration: 'none',
  fontSize: '0.88rem',
  fontWeight: 600,
  color: 'var(--ink)',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
    color: 'var(--accent)',
  },
})

const verifyHeroStyle = css({
  background: 'linear-gradient(135deg, #07192f 0%, #0d2e54 55%, #0e5266 100%)',
  color: '#f8fafc',
  borderRadius: '16px',
  padding: 'clamp(1.35rem, 1rem + 1.6vw, 2.1rem)',
  marginBlockEnd: '1.25rem',
  border: '1px solid rgba(255, 255, 255, 0.14)',
  boxShadow: 'var(--shadow-sm)',
  '@media (forced-colors: active)': {
    background: 'Canvas',
    color: 'CanvasText',
    borderColor: 'CanvasText',
  },
})

const eyebrowPillStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  padding: '0.24rem 0.65rem',
  borderRadius: '999px',
  fontSize: '0.73rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.05em',
  backgroundColor: 'rgba(255, 255, 255, 0.12)',
  border: '1px solid rgba(255, 255, 255, 0.24)',
  color: '#bae6fd',
  marginBlockEnd: '0.7rem',
  '@media (forced-colors: active)': {
    backgroundColor: 'Canvas',
    color: 'CanvasText',
    borderColor: 'CanvasText',
  },
})

const titleStyle = css({
  margin: '0 0 0.4rem',
  fontSize: 'clamp(1.5rem, 1.15rem + 1.3vw, 2rem)',
  fontWeight: 800,
  lineHeight: 1.18,
  letterSpacing: '-0.02em',
  color: '#ffffff',
  textWrap: 'balance',
  '@media (forced-colors: active)': { color: 'CanvasText' },
})

const subtitleStyle = css({
  margin: 0,
  color: 'rgba(226, 232, 240, 0.9)',
  fontSize: '0.94rem',
  lineHeight: 1.55,
  maxWidth: '64ch',
  textWrap: 'pretty',
  '@media (forced-colors: active)': { color: 'CanvasText' },
})

const searchFormStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(0, 1.4fr) minmax(0, 1fr) auto',
  gap: '0.85rem',
  alignItems: 'end',
  '@media (max-width: 720px)': {
    gridTemplateColumns: '1fr',
  },
})

const submitButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  gap: '0.45rem',
  minBlockSize: '44px',
  padding: '0.55rem 1.2rem',
  borderRadius: '8px',
  border: '1px solid transparent',
  backgroundColor: 'var(--accent)',
  color: 'var(--accent-ink)',
  fontFamily: 'inherit',
  fontWeight: 700,
  fontSize: '0.92rem',
  whiteSpace: 'nowrap',
  cursor: 'pointer',
  boxShadow: 'var(--shadow-xs)',
  transition: 'background-color 120ms ease, box-shadow 120ms ease',
  '&:hover:not(:disabled)': {
    backgroundColor: 'var(--accent-hover)',
    boxShadow: 'var(--shadow-sm)',
  },
})

const resultGapStyle = css({
  marginTop: '1rem',
})

const tableGapStyle = css({
  marginTop: '0.55rem',
})

const noMarginBottomStyle = css({
  marginBottom: 0,
})

const bannerRowIconStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.6rem',
})

const bannerRowStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '0.75rem',
  flexWrap: 'wrap',
})

const bannerTitleGroupStyle = css({
  display: 'flex',
  alignItems: 'flex-start',
  gap: '0.65rem',
  minWidth: 0,
})

const tinyTextStyle = css({
  fontSize: '0.82rem',
  marginTop: '0.2rem',
})

const supersededLineStyle = css({
  marginTop: '0.45rem',
  fontSize: '0.85rem',
})

const sectionGapStyle = css({
  marginTop: '1.25rem',
})

const detailsGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(min(100%, 220px), 1fr))',
  gap: '0.7rem',
  margin: '0.6rem 0 0',
})

const detailCellStyle = css({
  padding: '0.7rem 0.9rem',
  borderRadius: '9px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  minWidth: 0,
})

const dtStyle = css({
  fontSize: '0.72rem',
  fontWeight: 700,
  color: 'var(--muted)',
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
})

const ddStyle = css({
  margin: '0.2rem 0 0',
  fontSize: '0.92rem',
  color: 'var(--ink)',
  fontWeight: 600,
  overflowWrap: 'anywhere',
})

const wrapBreakStyle = css({
  wordBreak: 'break-all',
  fontSize: '0.78rem',
})
