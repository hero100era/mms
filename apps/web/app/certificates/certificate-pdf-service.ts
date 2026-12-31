import { createHash, randomBytes, X509Certificate } from 'node:crypto'
import { readFileSync } from 'node:fs'
import { RML2PDF } from 'rml2pdf'
import {
  EIDAS_LEVELS,
  P12Provider,
  PdfSigner,
  PemProvider,
  type SigningProvider,
  type VerificationResult,
} from 'pdf-signer'

import { isProductionEnv } from '../env.ts'
import { log } from '../logger.ts'
import {
  bindCertificateRml,
  type CertificateRenderContext,
} from './rml-template-binder.ts'

/**
 * Routes pdf-signer's default console logger through the app logger so
 * certificate tests honour MMS_LOG_LEVEL=silent and production gets
 * structured output instead of raw console lines.
 */
const pdfSignerLogger = {
  info: (message: unknown, ...args: unknown[]) => log('info', 'pdf_signer', { message: String(message), args }),
  warn: (message: unknown, ...args: unknown[]) => log('warn', 'pdf_signer', { message: String(message), args }),
  error: (message: unknown, ...args: unknown[]) => log('error', 'pdf_signer', { message: String(message), args }),
  trace: (message: unknown, ...args: unknown[]) => log('debug', 'pdf_signer', { message: String(message), args }),
}

export interface CertificateSigningConfig {
  provider: SigningProvider
  signerSubject: string
  signatureLevel: string
}

export interface RenderedCertificatePdf {
  pdf: Buffer
  pdfSha256: string
  signedAt: string | null
  signerSubject: string | null
  signatureLevel: string
  boundRml: string
}

/**
 * Generates an IMO FAL.5/Circ.39/Rev.2 Unique Tracking Number (UTN).
 * Format: MMS-YYYY-XXXXXXXXXXXXXXXX (16 uppercase hex chars = 64 bits of CSPRNG entropy).
 */
export function generateUtn(year = new Date().getUTCFullYear()): string {
  // CE-6: 64-bit CSPRNG token (16 uppercase hex chars) to prevent UTN enumeration.
  let token = randomBytes(8).toString('hex').toUpperCase()
  return `MMS-${year}-${token}`
}

function extractX509Subject(certPem?: string, certPath?: string): string | null {
  try {
    let pem = certPem || (certPath ? readFileSync(certPath, 'utf8') : '')
    if (!pem) return null
    let x509 = new X509Certificate(pem)
    let subject = x509.subject.replace(/\r?\n+/g, ', ').trim()
    return subject || null
  } catch {
    return null
  }
}

let cachedDevSigningConfig: Promise<CertificateSigningConfig> | null = null

async function createDevSelfSignedConfig(): Promise<CertificateSigningConfig> {
  if (!cachedDevSigningConfig) {
    cachedDevSigningConfig = (async () => {
      // Dynamic import of node-forge (installed as a dependency of pdf-signer)
      let forgeMod = (await import('node-forge' as string)) as { default?: any } & Record<string, any>
      let forge = forgeMod.default ?? forgeMod
      let caKeys = forge.pki.rsa.generateKeyPair(2048)
      let caCert = forge.pki.createCertificate()
      caCert.publicKey = caKeys.publicKey
      caCert.serialNumber = '01'
      caCert.validity.notBefore = new Date(Date.now() - 60_000)
      caCert.validity.notAfter = new Date(Date.now() + 365 * 24 * 60 * 60 * 1000)
      let caAttrs = [
        { name: 'commonName', value: 'MMS Root CA (Dev)' },
        { name: 'organizationName', value: 'Maritime Management Society' },
        { name: 'countryName', value: 'SG' },
      ]
      caCert.setSubject(caAttrs)
      caCert.setIssuer(caAttrs)
      caCert.setExtensions([
        { name: 'basicConstraints', cA: true },
        { name: 'keyUsage', keyCertSign: true, cRLSign: true },
        { name: 'subjectKeyIdentifier' },
      ])
      caCert.sign(caKeys.privateKey, forge.md.sha256.create())

      let leafKeys = forge.pki.rsa.generateKeyPair(2048)
      let leafCert = forge.pki.createCertificate()
      leafCert.publicKey = leafKeys.publicKey
      leafCert.serialNumber = '02'
      leafCert.validity.notBefore = new Date(Date.now() - 60_000)
      leafCert.validity.notAfter = new Date(Date.now() + 365 * 24 * 60 * 60 * 1000)
      let leafAttrs = [
        { name: 'commonName', value: 'MMS Electronic Certificate Authority (Dev)' },
        { name: 'organizationName', value: 'Maritime Management Society' },
        { name: 'countryName', value: 'SG' },
      ]
      leafCert.setSubject(leafAttrs)
      leafCert.setIssuer(caAttrs)
      leafCert.setExtensions([
        { name: 'basicConstraints', cA: false },
        { name: 'keyUsage', digitalSignature: true, nonRepudiation: true },
        { name: 'subjectKeyIdentifier' },
      ])
      leafCert.sign(caKeys.privateKey, forge.md.sha256.create())

      let certPem = forge.pki.certificateToPem(leafCert)
      let chainPem = forge.pki.certificateToPem(caCert)
      let keyPem = forge.pki.privateKeyToPem(leafKeys.privateKey)
      let provider = new PemProvider({ certPem, chainPem, keyPem, trustedRoots: [chainPem], logger: pdfSignerLogger })
      await provider.initialize()
      return {
        provider,
        signerSubject: 'CN=MMS Electronic Certificate Authority (Dev), O=Maritime Management Society',
        signatureLevel: EIDAS_LEVELS.BASELINE,
      }
    })()
  }
  return cachedDevSigningConfig
}

/**
 * Resolves the PAdES signing provider from environment variables:
 * 1. MMS_CERT_SIGN_P12_PATH (+ optional MMS_CERT_SIGN_P12_PASSWORD)
 * 2. MMS_CERT_SIGN_CERT_PEM + MMS_CERT_SIGN_KEY_PEM (or *_PATH variants)
 * 3. MMS_CERT_SIGN_DEV_SELF_SIGNED=1 (ephemeral dev/test self-signed RSA-2048 cert)
 * Returns null if signing is not configured (graceful unsigned fallback).
 */
export async function resolveSigningConfig(
  env: NodeJS.ProcessEnv = process.env,
): Promise<CertificateSigningConfig | null> {
  let isProd = isProductionEnv(env)
  if (isProd && env.MMS_CERT_SIGN_DEV_SELF_SIGNED === '1') {
    throw new Error(
      'Development self-signed certificate signing (MMS_CERT_SIGN_DEV_SELF_SIGNED=1) is prohibited in production.',
    )
  }

  let p12Path = env.MMS_CERT_SIGN_P12_PATH?.trim()
  if (p12Path) {
    let provider = new P12Provider({
      p12Path,
      password: env.MMS_CERT_SIGN_P12_PASSWORD ?? '',
      logger: pdfSignerLogger,
    })
    await provider.initialize()
    return {
      provider,
      signerSubject:
        env.MMS_CERT_SIGN_SUBJECT?.trim() || 'Maritime Management Society (P12)',
      signatureLevel: EIDAS_LEVELS.BASELINE,
    }
  }

  let certPem = env.MMS_CERT_SIGN_CERT_PEM?.trim()
  let keyPem = env.MMS_CERT_SIGN_KEY_PEM?.trim()
  let certPath = env.MMS_CERT_SIGN_CERT_PATH?.trim()
  let keyPath = env.MMS_CERT_SIGN_KEY_PATH?.trim()
  if ((certPem && keyPem) || (certPath && keyPath)) {
    let provider = new PemProvider({
      certPem,
      keyPem,
      certPath,
      keyPath,
      keyPassphrase: env.MMS_CERT_SIGN_KEY_PASSPHRASE,
      logger: pdfSignerLogger,
    })
    await provider.initialize()
    return {
      provider,
      signerSubject:
        extractX509Subject(certPem, certPath) ||
        env.MMS_CERT_SIGN_SUBJECT?.trim() ||
        'Maritime Management Society (PEM)',
      signatureLevel: EIDAS_LEVELS.BASELINE,
    }
  }

  if (env.MMS_CERT_SIGN_DEV_SELF_SIGNED === '1') {
    return createDevSelfSignedConfig()
  }

  if (isProd) {
    throw new Error(
      'Production certificate signing is not configured. Set MMS_CERT_SIGN_P12_PATH or MMS_CERT_SIGN_CERT_PEM/MMS_CERT_SIGN_KEY_PEM (or *_PATH variants).',
    )
  }

  return null
}

/**
 * Renders a bound RML certificate to PDF via packages/rml2pdf and optionally signs it
 * using packages/pdf-signer (PAdES Baseline).
 */
export async function renderAndSignCertificatePdf(
  rml: string,
  context: CertificateRenderContext,
  options?: {
    watermark?: string | null
    skipSign?: boolean
    signingConfig?: CertificateSigningConfig | null
  },
): Promise<RenderedCertificatePdf> {
  let boundRml = bindCertificateRml(rml, context, { watermark: options?.watermark })
  let converter = new RML2PDF()
  let unsignedPdf = await converter.fromString(boundRml)

  let finalPdf = unsignedPdf
  let signedAt: string | null = null
  let signerSubject: string | null = null
  let signatureLevel = 'unsigned'

  let shouldSign = !options?.skipSign && !context.cert.isDraft
  if (shouldSign) {
    let signing =
      options?.signingConfig !== undefined
        ? options.signingConfig
        : await resolveSigningConfig()
    if (signing) {
      let signer = new PdfSigner({
        eidasLevel: EIDAS_LEVELS.BASELINE,
        logger: pdfSignerLogger,
      })
      finalPdf = await signer.sign(unsignedPdf, signing.provider, {
        name: signing.signerSubject,
        reason: `Official e-Certificate ${context.cert.certificateNo ?? ''} (UTN ${context.cert.utn ?? ''})`.trim(),
        location: context.cert.placeOfIssue || context.flag.fullname || 'Head Office',
      })
      signedAt = new Date().toISOString()
      signerSubject = signing.signerSubject
      signatureLevel = signing.signatureLevel
    } else if (isProductionEnv()) {
      throw new Error('Production certificate issuance requires a configured signing provider.')
    }
  }

  let pdfSha256 = createHash('sha256').update(finalPdf).digest('hex')

  return {
    pdf: finalPdf,
    pdfSha256,
    signedAt,
    signerSubject,
    signatureLevel,
    boundRml,
  }
}

export async function verifySignedCertificatePdf(
  pdfBuffer: Buffer,
  options?: { verifyChain?: boolean; trustedCerts?: unknown[] },
): Promise<VerificationResult> {
  let signer = new PdfSigner({
    verifyChain: options?.verifyChain ?? false,
    trustedCerts: options?.trustedCerts,
    logger: pdfSignerLogger,
  })
  return signer.verify(pdfBuffer)
}
