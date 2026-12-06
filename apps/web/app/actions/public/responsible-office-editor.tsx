import type { Handle } from 'remix/component'

import { InlineSelectDialogEditor } from './inline-select-dialog-editor.tsx'

export interface ResponsibleOfficeOption {
  id: string
  code: string
  name: string
  unit_type: string
}

export interface ResponsibleOfficeEditorProps {
  dialogId: string
  action: string
  csrf: string
  currentOfficeId?: string | null
  currentOfficeName?: string | null
  emptyLabel?: string
  dialogTitle: string
  defaultReason: string
  officeUnits: ResponsibleOfficeOption[]
  hiddenFields?: Record<string, string>
}

export function ResponsibleOfficeEditor(handle: Handle<ResponsibleOfficeEditorProps>) {
  return () => {
    let {
      dialogId,
      action,
      csrf,
      currentOfficeId,
      currentOfficeName,
      emptyLabel = '—',
      dialogTitle,
      defaultReason,
      officeUnits,
      hiddenFields,
    } = handle.props

    return (
      <InlineSelectDialogEditor
        dialogId={dialogId}
        action={action}
        csrf={csrf}
        fieldName="responsible_office_unit_id"
        fieldLabel="Responsible Office (Station / Regional Office)"
        currentValue={currentOfficeId}
        currentDisplayName={currentOfficeName}
        emptyOptionLabel="-- Unassigned --"
        emptyLabel={emptyLabel}
        dialogTitle={dialogTitle}
        defaultReason={defaultReason}
        options={officeUnits.map((unit) => ({
          value: unit.id,
          label: `${unit.code} \u2014 ${unit.name} (${unit.unit_type})`,
        }))}
        hiddenFields={hiddenFields}
      />
    )
  }
}
