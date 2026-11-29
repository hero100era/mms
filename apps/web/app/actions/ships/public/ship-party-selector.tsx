import { clientEntry, css, on } from 'remix/component'
import type { Handle } from 'remix/component'
import type { OrganizationRow } from '@mms/pgrst-client'

import type { ShipPartyAffiliationInput } from '../types.ts'

export interface ShipPartySelectorProps {
  organizations: OrganizationRow[]
  partyRoles: Array<{ code: string; label: string }>
  initialParties?: ShipPartyAffiliationInput[]
}

const partyBoxStyle = css({
  marginTop: '1.25rem',
  marginBottom: '1.5rem',
  padding: '1rem',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  borderRadius: '8px',
})
const headerRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.75rem',
  flexWrap: 'wrap',
  paddingBottom: '0.45rem',
  marginBottom: '0.75rem',
  borderBottom: '1px solid var(--line)',
})
const sectionHeadingStyle = css({
  margin: 0,
  fontSize: '1.05rem',
  color: 'var(--ink)',
})
const rowGridStyle = css({
  display: 'grid',
  gridTemplateColumns: 'minmax(14rem, 1.5fr) minmax(12rem, 1fr) auto',
  gap: '0.75rem',
  alignItems: 'end',
  marginBottom: '0.75rem',
  '@media (max-width: 720px)': {
    gridTemplateColumns: '1fr',
  },
})
const fieldLabelStyle = css({
  display: 'block',
  fontWeight: 600,
  marginBottom: '0.35rem',
  fontSize: '0.9rem',
  color: 'var(--ink)',
})
const selectFieldStyle = css({
  width: '100%',
  padding: '0.5rem 0.65rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.95rem',
})
const secondaryButtonStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  padding: '0.45rem 0.85rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontWeight: 600,
  fontSize: '0.88rem',
  cursor: 'pointer',
})
const removeButtonStyle = css({
  minBlockSize: '38px',
  padding: '0.45rem 0.8rem',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--muted)',
  fontWeight: 600,
  fontSize: '0.86rem',
  cursor: 'pointer',
})
const hintTextStyle = css({
  color: 'var(--muted)',
  display: 'block',
  marginTop: '0.35rem',
  fontSize: '0.84rem',
})

export const ShipPartySelector = clientEntry(
  import.meta.url,
  function ShipPartySelector(handle: Handle<ShipPartySelectorProps>) {
    let nextRowKey = 1
    let initial = handle.props.initialParties
    let seed =
      initial && initial.length > 0
        ? initial
        : [{ org_id: '', party_role: 'registered_owner' }]
    let rows: Array<ShipPartyAffiliationInput & { rowKey: number }> = seed.map((item) => ({
      rowKey: nextRowKey++,
      org_id: item.org_id ?? '',
      party_role: item.party_role || 'registered_owner',
    }))

    return () => {
      let { organizations, partyRoles } = handle.props

      return (
        <div mix={partyBoxStyle}>
          <div mix={headerRowStyle}>
            <h2 mix={sectionHeadingStyle}>Client Organization Affiliations (Optional)</h2>
            <button
              type="button"
              mix={[
                secondaryButtonStyle,
                on('click', () => {
                  rows.push({
                    rowKey: nextRowKey++,
                    org_id: '',
                    party_role: 'registered_owner',
                  })
                  handle.update()
                }),
              ]}
            >
              + Add Organization Affiliation
            </button>
          </div>

          {rows.length === 0 ? (
            <p mix={hintTextStyle}>
              No organization affiliations added (internal register only). Click "+ Add Organization Affiliation" to link one or more organizations.
            </p>
          ) : (
            <div>
              {rows.map((row, idx) => (
                <div key={row.rowKey} mix={rowGridStyle}>
                  <div>
                    <label htmlFor={`ship-party-org-${row.rowKey}`} mix={fieldLabelStyle}>
                      Client Organization {idx + 1}
                    </label>
                    <select
                      id={`ship-party-org-${row.rowKey}`}
                      name="party_org_id"
                      mix={[
                        selectFieldStyle,
                        on('change', (event) => {
                          row.org_id = (event.currentTarget as HTMLSelectElement).value
                        }),
                      ]}
                    >
                      <option value="">-- None --</option>
                      {organizations.map((org) => (
                        <option key={org.id} value={org.id} selected={row.org_id === org.id}>
                          {org.name} ({org.org_type})
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <label htmlFor={`ship-party-role-${row.rowKey}`} mix={fieldLabelStyle}>
                      Organization Role
                    </label>
                    <select
                      id={`ship-party-role-${row.rowKey}`}
                      name="party_role"
                      mix={[
                        selectFieldStyle,
                        on('change', (event) => {
                          row.party_role = (event.currentTarget as HTMLSelectElement).value
                        }),
                      ]}
                    >
                      {partyRoles.map((roleOpt) => (
                        <option key={roleOpt.code} value={roleOpt.code} selected={row.party_role === roleOpt.code}>
                          {roleOpt.label}
                        </option>
                      ))}
                    </select>
                  </div>
                  <div>
                    <button
                      type="button"
                      mix={[
                        removeButtonStyle,
                        on('click', () => {
                          rows = rows.filter((r) => r.rowKey !== row.rowKey)
                          handle.update()
                        }),
                      ]}
                    >
                      Remove
                    </button>
                  </div>
                </div>
              ))}
            </div>
          )}

          <small mix={hintTextStyle}>
            Linking active client organizations (e.g. Registered Owner, DOC Company, ISM Manager) grants their external portal users visibility on /ships and enables survey requests on /requests/new.
          </small>
        </div>
      )
    }
  },
)
