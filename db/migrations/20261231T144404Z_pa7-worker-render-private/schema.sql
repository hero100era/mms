-- ===== schema: private  (pgschema 1.14.1) =====

set local search_path = private;

CREATE OR REPLACE FUNCTION pa_letter_render_complete(
    p_letter_id uuid,
    p_pdf_document_id uuid DEFAULT NULL,
    p_pdf_version_id uuid DEFAULT NULL,
    p_error text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = ''
AS $$
declare
  v_letter pa.letter;
begin
  select * into v_letter from pa.letter where id = p_letter_id for update;
  if not found then
    raise exception 'letter_not_found' using errcode = 'P0002';
  end if;

  perform private.set_change_context(
    case when p_error is null then 'PA letter PDF rendered' else 'PA letter PDF render failed' end
  );

  if p_error is null then
    update pa.letter
       set pdf_document_id = p_pdf_document_id,
           pdf_version_id = p_pdf_version_id,
           render_status = 'rendered',
           render_error = null
     where id = v_letter.id;
  else
    update pa.letter
       set render_status = 'failed',
           render_error = left(p_error, 2000)
     where id = v_letter.id;
  end if;
end;
$$;

REVOKE EXECUTE ON FUNCTION pa_letter_render_complete(p_letter_id uuid, p_pdf_document_id uuid, p_pdf_version_id uuid, p_error text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION pa_letter_render_complete(p_letter_id uuid, p_pdf_document_id uuid, p_pdf_version_id uuid, p_error text) TO worker;

-- ===== schema: api  (pgschema 1.14.1) =====

set local search_path = api;

GRANT EXECUTE ON FUNCTION pa_letter_render_complete(p_letter_id uuid, p_pdf_document_id uuid, p_pdf_version_id uuid, p_error text) TO PUBLIC;

REVOKE EXECUTE ON FUNCTION pa_letter_render_complete(p_letter_id uuid, p_pdf_document_id uuid, p_pdf_version_id uuid, p_error text) FROM worker;

DROP FUNCTION IF EXISTS pa_letter_render_complete(uuid, uuid, uuid, text);
