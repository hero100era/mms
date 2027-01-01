import crypto from 'node:crypto'
import { RML2PDF } from 'rml2pdf'
import { getStorage } from '../storage/service.ts'
import { getWorkerPool } from './worker-client.ts'
import { log, logError } from '../logger.ts'

export interface PaLetterPdfItem {
  document_no: string
  document_title: string
  discipline_row_code: string
  revision_label: string
  determination: string
  conditions_text: string | null
  requires_survey_verification: boolean
  verification_scope: string | null
}

export interface PaLetterPdfData {
  id: string
  letter_no: string
  letter_kind: string
  title: string
  summary_notes: string | null
  project_no: string
  project_title: string
  issued_at: string
  prepared_by_name: string | null
  issued_by_name: string | null
  items: PaLetterPdfItem[]
}

function escapeXml(value: string | null | undefined): string {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;')
}

function formatDetermination(code: string): string {
  switch (code) {
    case 'approved':
      return 'Approved'
    case 'approved_with_comments':
      return 'Approved with Comments'
    case 'examined_no_objection':
      return 'Examined — No Objection'
    case 'returned_for_resubmission':
      return 'Returned for Resubmission'
    case 'rejected':
      return 'Rejected'
    case 'noted_for_information':
      return 'Noted for Information'
    default:
      return code
  }
}

export function renderPaLetterRml(data: PaLetterPdfData): string {
  let rowsXml = data.items
    .map((item) => {
      let notes = [
        item.conditions_text ? `Conditions: ${item.conditions_text}` : null,
        item.requires_survey_verification
          ? `Survey Verification Required${item.verification_scope ? `: ${item.verification_scope}` : ''}`
          : null,
      ]
        .filter(Boolean)
        .join(' | ')

      return `<tr>
        <td><para style="cell">${escapeXml(item.document_no)}</para></td>
        <td><para style="cell">${escapeXml(item.document_title)}</para></td>
        <td><para style="cell">${escapeXml(item.revision_label)}</para></td>
        <td><para style="cell">${escapeXml(formatDetermination(item.determination))}</para></td>
        <td><para style="cell">${escapeXml(notes || '—')}</para></td>
      </tr>`
    })
    .join('\n')

  return `<?xml version="1.0" encoding="utf-8" standalone="no"?>
<!DOCTYPE document SYSTEM "rml.dtd">
<document filename="${escapeXml(data.letter_no)}.pdf">
  <template pageSize="A4" leftMargin="20mm" rightMargin="20mm" topMargin="22mm" bottomMargin="20mm">
    <pageTemplate id="main">
      <frame id="first" x1="20mm" y1="20mm" width="170mm" height="255mm"/>
    </pageTemplate>
  </template>
  <stylesheet>
    <paraStyle name="h1" fontName="Helvetica-Bold" fontSize="14" spaceAfter="6"/>
    <paraStyle name="h2" fontName="Helvetica-Bold" fontSize="11" spaceBefore="10" spaceAfter="4"/>
    <paraStyle name="meta" fontName="Helvetica" fontSize="9" leading="13" spaceAfter="2"/>
    <paraStyle name="body" fontName="Helvetica" fontSize="9.5" leading="14" spaceAfter="6"/>
    <paraStyle name="cell" fontName="Helvetica" fontSize="8" leading="11"/>
    <paraStyle name="cellHead" fontName="Helvetica-Bold" fontSize="8" leading="11"/>
    <blockTableStyle id="itemsTable">
      <lineStyle kind="GRID" colorName="#cccccc" thickness="0.5"/>
      <blockBackground colorName="#f1f5f9" start="0,0" stop="-1,0"/>
      <blockValign value="TOP"/>
      <blockTopPadding length="4"/>
      <blockBottomPadding length="4"/>
      <blockLeftPadding length="4"/>
      <blockRightPadding length="4"/>
    </blockTableStyle>
  </stylesheet>
  <story>
    <para style="h1">PLAN APPROVAL LETTER — ${escapeXml(data.letter_no)}</para>
    <para style="meta"><b>Project:</b> ${escapeXml(data.project_no)} — ${escapeXml(data.project_title)}</para>
    <para style="meta"><b>Subject:</b> ${escapeXml(data.title)}</para>
    <para style="meta"><b>Issued At:</b> ${escapeXml(data.issued_at)}</para>
    <para style="meta"><b>Prepared By:</b> ${escapeXml(data.prepared_by_name || '—')}   |   <b>Issued By:</b> ${escapeXml(data.issued_by_name || '—')}</para>
    ${data.summary_notes ? `<para style="h2">Summary Notes</para><para style="body">${escapeXml(data.summary_notes)}</para>` : ''}
    <para style="h2">Document Determinations</para>
    <blockTable colWidths="26mm,48mm,16mm,32mm,48mm" style="itemsTable" repeatRows="1">
      <tr>
        <td><para style="cellHead">Doc No.</para></td>
        <td><para style="cellHead">Title</para></td>
        <td><para style="cellHead">Rev</para></td>
        <td><para style="cellHead">Determination</para></td>
        <td><para style="cellHead">Conditions / Survey Attention</para></td>
      </tr>
      ${rowsXml}
    </blockTable>
  </story>
</document>`
}

export async function renderPaLetterPdf(data: PaLetterPdfData): Promise<Buffer> {
  let rml = renderPaLetterRml(data)
  let generator = new RML2PDF({ computePageCount: true })
  return generator.fromString(rml)
}

/**
 * Worker handler for `pa_letter_render` outbox jobs (ADR-0046 PA-7).
 */
export async function handlePaLetterRenderJob(letterId: string): Promise<void> {
  let pool = getWorkerPool()
  let client = await pool.connect()
  try {
    let letterRes = await client.query<{
      id: string
      letter_no: string
      letter_kind: string
      title: string
      summary_notes: string | null
      project_no: string
      project_title: string
      issued_at: string
      prepared_by_name: string | null
      issued_by_name: string | null
    }>(
      `select l.id, l.letter_no, l.letter_kind, l.title, l.summary_notes,
              p.project_no, p.title as project_title,
              to_char(l.issued_at at time zone 'UTC', 'YYYY-MM-DD HH24:MI "UTC"') as issued_at,
              private.user_display_name(l.prepared_by) as prepared_by_name,
              private.user_display_name(l.issued_by) as issued_by_name
         from pa.letter l
         join pa.project p on p.id = l.project_id
        where l.id = $1`,
      [letterId],
    )
    if (letterRes.rows.length === 0) {
      log('warn', 'pa_letter_render_missing', { letterId })
      return
    }
    let letter = letterRes.rows[0]

    let itemsRes = await client.query<PaLetterPdfItem>(
      `select d.document_no, d.title as document_title, d.discipline_row_code,
              r.revision_label, li.determination, li.conditions_text,
              li.requires_survey_verification, li.verification_scope
         from pa.letter_item li
         join pa.document d on d.id = li.document_id
         join pa.document_revision r on r.id = li.revision_id
        where li.letter_id = $1
        order by d.document_no, r.revision_label`,
      [letterId],
    )

    let pdfBuffer = await renderPaLetterPdf({ ...letter, items: itemsRes.rows })
    let sha256 = crypto.createHash('sha256').update(pdfBuffer)
    let sha256Hex = sha256.digest('hex')
    let fileName = `${letter.letter_no}.pdf`
    let storagePath = `pa-letters/${letter.id}/${fileName}`

    let storage = getStorage()
    let pdfFile = new File([new Uint8Array(pdfBuffer)], `${letter.letter_no ?? letter.id}.pdf`, {
    type: 'application/pdf',
  })
  await storage.put(storagePath, pdfFile)

    let docRes = await client.query<{ document_id: string; version_id: string }>(
      `with doc as (
         insert into core.document (entity_type, entity_id, doc_type, title)
         values ('pa_letter', $1, 'pa_approval_letter', $2)
         on conflict (entity_type, entity_id, doc_type) do update
           set title = excluded.title
         returning id
       ),
       next_rev as (
         select coalesce(max(revision_no), 0) + 1 as rev
           from core.document_version
          where document_id = (select id from doc)
       ),
       ver as (
         insert into core.document_version (
           document_id, revision_no, storage_path, file_name, mime_type,
           byte_size, sha256, scan_status, scanned_at, scanner_engine
         )
         select (select id from doc), (select rev from next_rev), $3, $4, 'application/pdf',
                $5, decode($6, 'hex'), 'clean', now(), 'mms-pa-renderer'
         returning id, document_id
       )
       select document_id, id as version_id from ver`,
      [letter.id, `${letter.letter_no} — ${letter.title}`, storagePath, fileName, pdfBuffer.length, sha256Hex],
    )

    let { document_id, version_id } = docRes.rows[0]
    await client.query(`select private.pa_letter_render_complete($1, $2, $3, null)`, [
      letter.id,
      document_id,
      version_id,
    ])
    log('info', 'pa_letter_rendered', { letterId: letter.id, letterNo: letter.letter_no, versionId: version_id })
  } catch (err) {
    let msg = err instanceof Error ? err.message : String(err)
    logError('pa_letter_render_failed', err, { letterId })
    try {
      await client.query(`select private.pa_letter_render_complete($1, null, null, $2)`, [letterId, msg])
    } catch {
      // ignore secondary failure
    }
    throw err
  } finally {
    client.release()
  }
}
