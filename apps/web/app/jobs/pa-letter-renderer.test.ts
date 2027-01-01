import { describe, it } from 'node:test'
import assert from 'node:assert/strict'

import { renderPaLetterRml, renderPaLetterPdf, type PaLetterPdfData } from './pa-letter-renderer.ts'

const SAMPLE_LETTER: PaLetterPdfData = {
  id: '01950000-0000-7000-8000-000000000001',
  letter_no: 'PA-SHA-2026-0001',
  letter_kind: 'approval',
  title: 'Hull Structural Drawings — Midship Section & Bulkheads',
  summary_notes: 'Reviewed against MMS Rules 2026 Pt. 3 Ch. 1.',
  issued_at: '2026-12-31T12:00:00Z',
  issued_by_name: 'A. Reviewer',
  prepared_by_name: 'B. Engineer',
  project_no: 'PA-2026-0001',
  project_title: '64,000 DWT Ultramax Series <Hull & Machinery>',
  items: [
    {
      document_no: 'HULL-001',
      document_title: 'Midship Section & Scantlings',
      discipline_row_code: 'PA_2A',
      revision_label: 'A',
      determination: 'approved_with_comments',
      conditions_text: 'Verify fillet weld throat thickness on site.',
      requires_survey_verification: true,
      verification_scope: 'Confirm weld size during block assembly survey.',
    },
  ],
}

describe('ADR-0046 RML2PDF Plan Approval Letter Renderer', () => {
  it('escapes XML entities in RML output and includes letter details', () => {
    let rml = renderPaLetterRml(SAMPLE_LETTER)
    assert.ok(rml.includes('PA-SHA-2026-0001'))
    assert.ok(rml.includes('64,000 DWT Ultramax Series &lt;Hull &amp; Machinery&gt;'))
    assert.ok(rml.includes('HULL-001'))
    assert.ok(rml.includes('Confirm weld size during block assembly survey.'))
  })

  it('compiles a valid PDF buffer via rml2pdf', async () => {
    let pdf = await renderPaLetterPdf(SAMPLE_LETTER)
    assert.ok(Buffer.isBuffer(pdf))
    assert.ok(pdf.length > 500, 'Expected non-trivial PDF output')
    assert.equal(pdf.subarray(0, 5).toString('ascii'), '%PDF-')
  })
})
