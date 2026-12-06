import assert from 'node:assert/strict'
import { describe, it } from 'remix/test'

import { buildSurveyScopeAttachment } from './survey-scope-attachment.ts'

describe('buildSurveyScopeAttachment', () => {
  it('formats a complete vessel survey scope attachment', () => {
    let attachment = buildSurveyScopeAttachment({
      request_no: 'SR-202612-01001',
      request_kind: 'ship',
      ship_name: 'MV Acme Horizon',
      ship_imo_number: '9111222',
      org_name: 'Acme Shipping Line',
      station_name: 'Shanghai Station',
      port_name: 'Port of Shanghai',
      port_country: 'CN',
      port_code: 'CNSHA',
      estimated_arrival: '2026-12-10T08:30:00Z',
      estimated_departure: '2026-12-12T18:00:00Z',
      survey_items: [
        { code: 'CL-A', name: 'Annual Class Survey', description: 'Annual hull and machinery' },
        { code: 'CL-I', name: 'Intermediate Survey', description: null },
      ],
      scope_description: 'Inspect cargo hold #2 hatch cover seals.',
      agent_contact: {
        name: 'Oceanic Port Services',
        email: 'ops@oceanic.example.com',
        phone: '+86 21 5555 1234',
      },
      reason: 'Initial submission for station triage',
    })

    assert.equal(attachment.filename, 'survey-scope-SR-202612-01001.txt')
    assert.equal(attachment.contentType, 'text/plain; charset=utf-8')
    assert.match(attachment.content, /Request No: SR-202612-01001/)
    assert.match(attachment.content, /Request Type: Vessel Survey/)
    assert.match(attachment.content, /Vessel: MV Acme Horizon \(IMO 9111222\)/)
    assert.match(attachment.content, /Port: Port of Shanghai, CN \(CNSHA\)/)
    assert.match(attachment.content, /- Annual Class Survey \(CL-A\) — Annual hull and machinery/)
    assert.match(attachment.content, /- Intermediate Survey \(CL-I\)/)
    assert.match(attachment.content, /Inspect cargo hold #2 hatch cover seals\./)
    assert.match(attachment.content, /Oceanic Port Services/)
  })

  it('formats DOC audit scope attachments without vessel lines', () => {
    let attachment = buildSurveyScopeAttachment({
      request_no: 'SR 2026/02',
      request_kind: 'doc',
      org_name: 'Acme Shipping Line',
      station_name: 'East China Regional Office',
      port_name: 'Company Office (DOC)',
      port_country: 'CN',
      survey_items: [{ code: 'DOC-A', name: 'Annual DOC Audit', description: null }],
    })

    assert.equal(attachment.filename, 'survey-scope-SR-2026-02.txt')
    assert.match(attachment.content, /Request Type: Company DOC Audit/)
    assert.match(attachment.content, /- Annual DOC Audit \(DOC-A\)/)
    assert.ok(!attachment.content.includes('Vessel:'))
  })

  it('sanitizes CR/LF in single-line metadata fields and marks resubmissions', () => {
    let attachment = buildSurveyScopeAttachment({
      request_no: 'SR-202612-01002\r\nBcc: evil@attacker.test',
      request_kind: 'ship',
      is_resubmission: true,
      ship_name: 'MV Safe\r\nInjected',
      org_name: 'Acme\nLine',
      station_name: 'Shanghai\rStation',
      port_name: 'Shanghai\nPort',
      survey_items: [{ code: 'CL-A', name: 'Annual\r\nSurvey', description: 'Hull\nCheck' }],
    })

    assert.match(attachment.content, /Status: Resubmitted \(Clarification Provided\)/)
    assert.match(attachment.content, /Vessel: MV Safe Injected/)
    assert.match(attachment.content, /Requesting Organization: Acme Line/)
    assert.ok(!attachment.content.includes('\r'))
  })
})
