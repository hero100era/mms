import type { Handle } from 'remix/component'
import { css } from 'remix/component'

import { routes } from '../../../routes.ts'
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
  tableRegionStyle,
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
          <header mix={headerBoxStyle}>
            <div mix={eyebrowStyle}>IMO FAL.5/Circ.39/Rev.2 Electronic Certificate Verification</div>
            <h1 mix={titleStyle}>Verify Electronic Certificate</h1>
            <p mix={subtitleStyle}>
              Enter the Unique Tracking Number (UTN) printed on the certificate or scan the QR code
              to verify authenticity, validity status, endorsements, and digital signature
              integrity.
            </p>
          </header>

          <section mix={panelCardStyle}>
            <form method="get" action={routes.verify.index.href()} mix={searchFormStyle}>
              <div mix={fieldGroupStyle}>
                <label htmlFor="verify-utn" mix={fieldLabelStyle}>
                  Unique Tracking Number (UTN) *
                </label>
                <input
                  id="verify-utn"
                  name="utn"
                  type="text"
                  required
                  maxLength={64}
                  defaultValue={utnQuery}
                  placeholder="e.g. MMS-2026-A1B2C3D4"
                  mix={inputFieldStyle}
                />
              </div>

              <div mix={fieldGroupStyle}>
                <label htmlFor="verify-imo" mix={fieldLabelStyle}>
                  IMO Number (optional)
                </label>
                <input
                  id="verify-imo"
                  name="imo"
                  type="text"
                  maxLength={12}
                  defaultValue={imoQuery}
                  placeholder="e.g. 9876543"
                  mix={inputFieldStyle}
                />
              </div>

              <div mix={submitWrapStyle}>
                <button type="submit" mix={primaryLinkButtonStyle}>
                  Verify Certificate
                </button>
              </div>
            </form>
          </section>

          {error ? <div mix={[alertBannerStyle, resultGapStyle]}>{error}</div> : null}

          {result ? (
            <section mix={[panelCardStyle, resultGapStyle]}>
              {!result.found ? (
                <div mix={alertBannerStyle}>
                  <strong>Certificate not found.</strong> No electronic certificate matches UTN{' '}
                  <span mix={monoTextStyle}>{utnQuery}</span>
                  {imoQuery ? ` and IMO ${imoQuery}` : ''}. Please check the tracking number and try
                  again.
                </div>
              ) : (
                <>
                  <div
                    mix={result.isValid ? successBannerStyle : alertBannerStyle}
                  >
                    <div mix={bannerRowStyle}>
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
                    <div>
                      <dt mix={dtStyle}>Certificate Type</dt>
                      <dd mix={ddStyle}>
                        {result.certTypeName} ({result.certCode})
                      </dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>Validity Type</dt>
                      <dd mix={ddStyle}>
                        {result.validityTypeName} ({result.validityType})
                      </dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>Ship Name</dt>
                      <dd mix={ddStyle}>{result.shipName || '—'}</dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>IMO Number</dt>
                      <dd mix={[ddStyle, monoTextStyle]}>{result.imoNumber || '—'}</dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>Flag Administration</dt>
                      <dd mix={ddStyle}>
                        {result.flagName || result.flagCode || '—'}
                      </dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>Issuing Organization</dt>
                      <dd mix={ddStyle}>{result.issuingSocietyCode || 'MMS'}</dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>Date of Issue</dt>
                      <dd mix={ddStyle}>{result.issueDate || '—'}</dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>Expiry / Extended Date</dt>
                      <dd mix={ddStyle}>
                        {result.extendedDate
                          ? `${result.extendedDate} (extended from ${result.expiryDate ?? '—'})`
                          : result.expiryDate || '—'}
                      </dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>Place of Issue</dt>
                      <dd mix={ddStyle}>{result.placeOfIssue || '—'}</dd>
                    </div>
                  </dl>

                  <h2 mix={[sectionTitleStyle, sectionGapStyle]}>Digital Integrity &amp; PAdES Signature</h2>
                  <dl mix={detailsGridStyle}>
                    <div>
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
                    <div>
                      <dt mix={dtStyle}>Signer</dt>
                      <dd mix={ddStyle}>{result.signerSubject || '—'}</dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>Signed Timestamp (UTC)</dt>
                      <dd mix={ddStyle}>{result.signedAt || '—'}</dd>
                    </div>
                    <div>
                      <dt mix={dtStyle}>PDF SHA-256 Digest</dt>
                      <dd mix={[ddStyle, monoTextStyle, wrapBreakStyle]}>
                        {result.pdfSha256 || '—'}
                      </dd>
                    </div>
                  </dl>

                  {result.endorsements && result.endorsements.length > 0 ? (
                    <>
                      <h2 mix={[sectionTitleStyle, sectionGapStyle]}>Recorded Endorsements</h2>
                      <div mix={tableRegionStyle}>
                        <table mix={dataTableStyle}>
                          <thead>
                            <tr>
                              <th>Kind</th>
                              <th>Anniversary</th>
                              <th>Endorsed Date</th>
                              <th>Place</th>
                            </tr>
                          </thead>
                          <tbody>
                            {result.endorsements.map((e, i) => (
                              <tr key={`${e.kind}-${e.endorsedDate}-${i}`}>
                                <td>{e.kind}</td>
                                <td>{e.anniversaryIndex ?? '—'}</td>
                                <td>{e.endorsedDate}</td>
                                <td>{e.placeEndorsed || '—'}</td>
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
  maxWidth: '58rem',
})

const headerBoxStyle = css({
  marginBottom: '1.25rem',
})

const eyebrowStyle = css({
  fontSize: '0.76rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.06em',
  color: 'var(--accent)',
  marginBottom: '0.3rem',
})

const titleStyle = css({
  margin: '0 0 0.35rem',
  fontSize: '1.65rem',
  fontWeight: 700,
  color: 'var(--ink)',
})

const subtitleStyle = css({
  margin: 0,
  color: 'var(--muted)',
  fontSize: '0.92rem',
})

const searchFormStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(14rem, 1.4fr) minmax(10rem, 1fr) auto',
  gap: '0.75rem',
  alignItems: 'end',
})

const submitWrapStyle = css({
  paddingBottom: '0.1rem',
})

const resultGapStyle = css({
  marginTop: '1rem',
})

const bannerRowStyle = css({
  display: 'flex',
  justifyContent: 'space-between',
  alignItems: 'center',
  gap: '0.75rem',
  flexWrap: 'wrap',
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
  marginTop: '1.15rem',
})

const detailsGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'repeat(auto-fit, minmax(15rem, 1fr))',
  gap: '0.75rem 1.25rem',
  margin: '0.5rem 0 0',
})

const dtStyle = css({
  fontSize: '0.76rem',
  fontWeight: 600,
  color: 'var(--muted)',
  textTransform: 'uppercase',
  letterSpacing: '0.03em',
})

const ddStyle = css({
  margin: '0.15rem 0 0',
  fontSize: '0.92rem',
  color: 'var(--ink)',
  fontWeight: 500,
})

const wrapBreakStyle = css({
  wordBreak: 'break-all',
  fontSize: '0.78rem',
})
