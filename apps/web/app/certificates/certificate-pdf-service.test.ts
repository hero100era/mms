import assert from 'node:assert/strict'
import { describe, it } from 'node:test'

import {
  bindCertificateRml,
  buildSampleRenderContext,
  extractFormFieldsFromRml,
  validateCertificateTemplateRml,
} from './rml-template-binder.ts'
import {
  generateUtn,
  renderAndSignCertificatePdf,
  verifySignedCertificatePdf,
} from './certificate-pdf-service.ts'

const SAMPLE_RML = `<?xml version="1.0" encoding="utf-8" standalone="no"?>
<document filename="test-cert.pdf">
  <template pageSize="(595.27, 841.89)" leftMargin="42" rightMargin="42" topMargin="46" bottomMargin="56">
    <pageTemplate id="main">
      <frame id="body" x1="42" y1="62" width="511.27" height="726"/>
      <pageGraphics>
        <setFont name="Helvetica" size="8"/>
        <drawString x="42" y="40">UTN: {{cert.utn}}</drawString>
      </pageGraphics>
    </pageTemplate>
  </template>
  <stylesheet>
    <paraStyle name="Title" fontName="Helvetica-Bold" fontSize="14" leading="18" alignment="CENTER"/>
    <paraStyle name="Body" fontName="Helvetica" fontSize="9" leading="13"/>
  </stylesheet>
  <story>
    <para style="Title">{{cert.certTypeName}} — {{ship.name}}</para>
    <para style="Body">Owner: {{party.owner.name}} | Flag: {{flag.fullname}}</para>
    <para style="Body">Summer Freeboard: {{form.freeboard_summer_mm}} mm | Remarks: {{form.special_remarks}}</para>
    <blockTable colWidths="120,100,120,170">
      <tr><td>Kind</td><td>Date</td><td>Place</td><td>Remarks</td></tr>
      {{#each endorsements}}
      <tr><td>{{this.kind}}</td><td>{{this.endorsedDate}}</td><td>{{this.placeEndorsed}}</td><td>{{this.remarks}}</td></tr>
      {{/each}}
    </blockTable>
    <barCode code="QR" height="64" width="64">{{verify.url}}</barCode>
  </story>
</document>`

describe('ADR-0045 RML template binder & PAdES certificate PDF service', () => {
  it('auto-discovers {{form.*}} fields and preserves admin-edited schema metadata', () => {
    let fields = extractFormFieldsFromRml(SAMPLE_RML, [
      {
        key: 'freeboard_summer_mm',
        label: 'Summer Freeboard (mm)',
        type: 'number',
        section: 'Freeboards',
        required: true,
      },
    ])
    assert.equal(fields.length, 2)
    assert.equal(fields[0].key, 'freeboard_summer_mm')
    assert.equal(fields[0].label, 'Summer Freeboard (mm)')
    assert.equal(fields[0].type, 'number')
    assert.equal(fields[0].required, true)
    assert.equal(fields[1].key, 'special_remarks')
    assert.equal(fields[1].type, 'textarea')
  })

  it('validates well-formed RML and rejects broken XML', async () => {
    let ok = await validateCertificateTemplateRml(SAMPLE_RML)
    assert.equal(ok.valid, true)
    assert.equal(ok.errors.length, 0)
    assert.equal(ok.discoveredFormFields.length, 2)

    let bad = await validateCertificateTemplateRml('<document><story><para>Unclosed</document>')
    assert.equal(bad.valid, false)
    assert.ok(bad.errors.length > 0)
  })

  it('escapes XML characters, expands endorsements, and injects watermarks', () => {
    let ctx = buildSampleRenderContext('LL', extractFormFieldsFromRml(SAMPLE_RML))
    ctx.ship.name = 'MV ALPHA & <BETA>'
    ctx.form.freeboard_summer_mm = '2450'
    ctx.form.special_remarks = 'Restricted < 20 nm & "coastal"'
    ctx.cert.isDraft = true

    let bound = bindCertificateRml(SAMPLE_RML, ctx)
    assert.ok(bound.includes('MV ALPHA &amp; &lt;BETA&gt;'))
    assert.ok(bound.includes('Restricted &lt; 20 nm &amp; &quot;coastal&quot;'))
    assert.ok(bound.includes('Annual Survey (1st)'))
    assert.ok(bound.includes('DRAFT — NOT FOR USE'))

    // Empty endorsements renders clean fallback table row
    ctx.endorsements = []
    ctx.cert.isDraft = false
    ctx.cert.isWithdrawn = true
    let withdrawnBound = bindCertificateRml(SAMPLE_RML, ctx)
    assert.ok(withdrawnBound.includes('No endorsements recorded.'))
    assert.ok(withdrawnBound.includes('WITHDRAWN'))
  })

  it('renders a valid PDF via rml2pdf and signs & verifies it via pdf-signer (PAdES)', async () => {
    let prevDev = process.env.MMS_CERT_SIGN_DEV_SELF_SIGNED
    process.env.MMS_CERT_SIGN_DEV_SELF_SIGNED = '1'
    try {
      let ctx = buildSampleRenderContext('LL', extractFormFieldsFromRml(SAMPLE_RML))
      ctx.cert.isDraft = false
      ctx.cert.utn = generateUtn(2026)
      assert.match(ctx.cert.utn, /^MMS-2026-[0-9A-F]{8}$/)

      let rendered = await renderAndSignCertificatePdf(SAMPLE_RML, ctx)
      assert.ok(rendered.pdf.subarray(0, 5).toString('ascii') === '%PDF-')
      assert.equal(rendered.pdfSha256.length, 64)
      assert.equal(rendered.signatureLevel, 'baseline')
      assert.ok(rendered.signedAt)
      assert.ok(rendered.signerSubject?.includes('Maritime Management Society'))

      let verified = await verifySignedCertificatePdf(rendered.pdf)
      assert.equal(verified.valid, true, `Expected valid PAdES signature, got: ${JSON.stringify(verified)}`)
    } finally {
      if (prevDev === undefined) delete process.env.MMS_CERT_SIGN_DEV_SELF_SIGNED
      else process.env.MMS_CERT_SIGN_DEV_SELF_SIGNED = prevDev
    }
  })
})
