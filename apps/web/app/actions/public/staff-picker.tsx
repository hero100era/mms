import { clientEntry, css, on, ref } from 'remix/component'
import type { Handle } from 'remix/component'

export interface StaffPickerOption {
  id: string
  displayName: string
  email?: string | null
  jobTitle?: string | null
  unitCode?: string | null
  unitName?: string | null
  status?: string | null
  badge?: string | null
  badgeTone?: 'success' | 'info' | 'warn' | 'neutral'
  detail?: string | null
}

export interface StaffPickerUnitOption {
  id: string
  code: string
  name: string
  unitType?: string | null
}

export interface StaffPickerProps {
  id: string
  name: string
  initialSelected?: StaffPickerOption | null
  /** Pre-ranked candidate list (e.g. job_assignable_staff) for instant local search & filtering */
  options?: StaffPickerOption[]
  /** Server search endpoint (default '/staff/search') */
  searchUrl?: string
  /** Exclude a user ID (e.g. four-eyes SoD) */
  excludeUserId?: string
  /** Include suspended/inactive internal users (HR/sysadmin only) */
  includeInactive?: boolean
  /** Show an inline office/unit filter inside the popover (default true) */
  enableUnitFilter?: boolean
  required?: boolean
  placeholder?: string
  /** Label shown when optional and nothing is selected */
  emptyLabel?: string
  /** Auto-submit enclosing form when a staff member is selected */
  autoSubmit?: boolean
  /** Compact density for toolbars or table cells */
  compact?: boolean
  /** Current user's ID if a self-selection note should be highlighted */
  selfUserId?: string
  selfNote?: string
}

interface StaffSearchResponse {
  items?: StaffPickerOption[]
  hasMore?: boolean
  units?: StaffPickerUnitOption[]
}

// Module-level unit cache shared across all StaffPicker instances on a page.
let cachedUnits: StaffPickerUnitOption[] | null = null

const rootStyle = css({
  position: 'relative',
  width: '100%',
  minWidth: '14rem',
})

const compactRootStyle = css({
  position: 'relative',
  width: '100%',
  minWidth: '13rem',
  maxWidth: '22rem',
})

const controlShellStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.35rem',
  width: '100%',
  boxSizing: 'border-box',
  padding: '0.32rem 0.55rem',
  minBlockSize: '38px',
  borderRadius: '7px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  '&:focus-within': {
    outline: '2px solid var(--accent)',
    outlineOffset: '1px',
  },
})

const compactControlShellStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.3rem',
  width: '100%',
  boxSizing: 'border-box',
  padding: '0.22rem 0.45rem',
  minBlockSize: '32px',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  '&:focus-within': {
    outline: '2px solid var(--accent)',
    outlineOffset: '1px',
  },
})

const searchInputStyle = css({
  flex: 1,
  minWidth: '6rem',
  border: 'none',
  outline: 'none',
  backgroundColor: 'transparent',
  color: 'var(--ink)',
  fontSize: '0.88rem',
  fontFamily: 'inherit',
  padding: '0.1rem 0',
})

const compactSearchInputStyle = css({
  flex: 1,
  minWidth: '5rem',
  border: 'none',
  outline: 'none',
  backgroundColor: 'transparent',
  color: 'var(--ink)',
  fontSize: '0.82rem',
  fontFamily: 'inherit',
  padding: '0.05rem 0',
})

const selectedChipStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
  width: '100%',
  minWidth: 0,
  cursor: 'pointer',
})

const selectedTextStyle = css({
  display: 'flex',
  flexDirection: 'column',
  minWidth: 0,
  flex: 1,
  lineHeight: 1.25,
})

const selectedNameRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.35rem',
  minWidth: 0,
})

const selectedNameStyle = css({
  fontSize: '0.86rem',
  fontWeight: 600,
  color: 'var(--ink)',
  whiteSpace: 'nowrap',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
})

const selectedMetaStyle = css({
  fontSize: '0.74rem',
  color: 'var(--muted)',
  whiteSpace: 'nowrap',
  overflow: 'hidden',
  textOverflow: 'ellipsis',
})

const iconBtnStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  flexShrink: 0,
  width: '1.45rem',
  height: '1.45rem',
  borderRadius: '999px',
  border: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--muted)',
  fontSize: '0.85rem',
  lineHeight: 1,
  cursor: 'pointer',
  padding: 0,
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
    color: 'var(--ink)',
  },
})

const popoverStyle = css({
  position: 'absolute',
  left: 0,
  right: 0,
  top: 'calc(100% + 0.3rem)',
  zIndex: 60,
  minWidth: '18rem',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line-strong)',
  borderRadius: '9px',
  boxShadow: '0 14px 36px rgba(15, 23, 42, 0.2)',
  overflow: 'hidden',
})

const filterBarStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.45rem',
  padding: '0.45rem 0.6rem',
  borderBottom: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
})

const filterLabelStyle = css({
  fontSize: '0.72rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.04em',
  color: 'var(--muted)',
  flexShrink: 0,
})

const unitFilterSelectStyle = css({
  flex: 1,
  minWidth: 0,
  padding: '0.24rem 0.45rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.78rem',
})

const listStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: '0.25rem 0',
  maxHeight: '17rem',
  overflowY: 'auto',
})

const optionBtnStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.12rem',
  width: '100%',
  boxSizing: 'border-box',
  padding: '0.48rem 0.72rem',
  border: 'none',
  backgroundColor: 'transparent',
  color: 'var(--ink)',
  textAlign: 'left',
  fontFamily: 'inherit',
  cursor: 'pointer',
  '&:hover': {
    backgroundColor: 'var(--row-hover)',
  },
})

const optionActiveStyle = css({
  backgroundColor: 'var(--row-hover)',
})

const optionSelectedStyle = css({
  backgroundColor: 'var(--panel-subtle)',
})

const optionTopRowStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
})

const optionNameStyle = css({
  fontSize: '0.86rem',
  fontWeight: 600,
  color: 'var(--ink)',
})

const optionSubStyle = css({
  fontSize: '0.76rem',
  color: 'var(--muted)',
  lineHeight: 1.3,
})

const optionDetailStyle = css({
  fontSize: '0.74rem',
  color: 'var(--muted)',
  lineHeight: 1.3,
})

const footerStyle = css({
  padding: '0.4rem 0.72rem',
  borderTop: '1px solid var(--line)',
  backgroundColor: 'var(--panel-subtle)',
  fontSize: '0.74rem',
  color: 'var(--muted)',
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.5rem',
})

const emptyStateStyle = css({
  padding: '0.75rem 0.85rem',
  fontSize: '0.82rem',
  color: 'var(--muted)',
})

const badgeBase = {
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.06rem 0.42rem',
  borderRadius: '999px',
  fontSize: '0.7rem',
  fontWeight: 700,
  flexShrink: 0,
}

const badgeStyles = {
  success: css({ ...badgeBase, backgroundColor: 'var(--success-bg)', color: 'var(--success-ink)' }),
  info: css({ ...badgeBase, backgroundColor: 'rgba(37, 99, 235, 0.12)', color: 'var(--accent)' }),
  warn: css({ ...badgeBase, backgroundColor: 'var(--warn-bg)', color: 'var(--warn-ink)' }),
  neutral: css({ ...badgeBase, backgroundColor: 'var(--panel-subtle)', color: 'var(--muted)', border: '1px solid var(--line)' }),
}

function formatMeta(opt: StaffPickerOption): string {
  let parts: string[] = []
  if (opt.unitCode) {
    parts.push(opt.unitName ? `${opt.unitCode} (${opt.unitName})` : opt.unitCode)
  } else if (opt.unitName) {
    parts.push(opt.unitName)
  }
  if (opt.jobTitle) parts.push(opt.jobTitle)
  if (opt.email) parts.push(opt.email)
  if (opt.status && opt.status !== 'active') parts.push(opt.status)
  return parts.join(' · ')
}

function filterLocalOptions(
  options: StaffPickerOption[],
  query: string,
  unitCodeFilter: string,
  excludeUserId?: string,
): { items: StaffPickerOption[]; hasMore: boolean } {
  let q = query.trim().toLowerCase()
  let tokens = q ? q.split(/\s+/).filter(Boolean) : []
  let filtered = options.filter((opt) => {
    if (excludeUserId && opt.id === excludeUserId) return false
    if (unitCodeFilter && (opt.unitCode ?? '') !== unitCodeFilter) return false
    if (tokens.length === 0) return true
    let hay = [
      opt.displayName,
      opt.email,
      opt.unitCode,
      opt.unitName,
      opt.jobTitle,
      opt.badge,
      opt.detail,
    ]
      .filter(Boolean)
      .join(' ')
      .toLowerCase()
    return tokens.every((t) => hay.includes(t))
  })
  const MAX_LOCAL = 40
  return {
    items: filtered.slice(0, MAX_LOCAL),
    hasMore: filtered.length > MAX_LOCAL,
  }
}

export const StaffPicker = clientEntry(
  import.meta.url,
  function StaffPicker(handle: Handle<StaffPickerProps>) {
    let selected: StaffPickerOption | null = handle.props.initialSelected ?? null
    let lastInitialId: string | null = handle.props.initialSelected?.id ?? null
    let query = ''
    let unitFilter = ''
    let open = false
    let loading = false
    let loadError: string | null = null
    let results: StaffPickerOption[] = []
    let hasMore = false
    let activeIndex = 0
    let units: StaffPickerUnitOption[] = cachedUnits ?? []
    let debounceTimer: ReturnType<typeof setTimeout> | null = null
    let activeFetch: AbortController | null = null
    let rootEl: HTMLDivElement | null = null
    let inputEl: HTMLInputElement | null = null
    let hiddenInputEl: HTMLInputElement | null = null

    function isLocalMode(): boolean {
      return Array.isArray(handle.props.options)
    }

    function getLocalUnits(): StaffPickerUnitOption[] {
      let opts = handle.props.options ?? []
      let map = new Map<string, StaffPickerUnitOption>()
      for (let o of opts) {
        if (o.unitCode && !map.has(o.unitCode)) {
          map.set(o.unitCode, {
            id: o.unitCode,
            code: o.unitCode,
            name: o.unitName ?? o.unitCode,
          })
        }
      }
      return Array.from(map.values()).sort((a, b) => a.code.localeCompare(b.code))
    }

    async function runSearch(immediate = false) {
      if (isLocalMode()) {
        let local = filterLocalOptions(
          handle.props.options ?? [],
          query,
          unitFilter,
          handle.props.excludeUserId,
        )
        results = local.items
        hasMore = local.hasMore
        loading = false
        loadError = null
        activeIndex = 0
        handle.update()
        return
      }

      if (debounceTimer) {
        clearTimeout(debounceTimer)
        debounceTimer = null
      }

      let execute = async () => {
        if (activeFetch) {
          activeFetch.abort()
        }
        let controller = new AbortController()
        activeFetch = controller
        loading = true
        loadError = null
        handle.update()

        try {
          let params = new URLSearchParams()
          if (query.trim()) params.set('q', query.trim())
          if (unitFilter) params.set('unit_id', unitFilter)
          if (handle.props.excludeUserId) params.set('exclude', handle.props.excludeUserId)
          if (handle.props.includeInactive) params.set('include_inactive', '1')
          params.set('limit', '20')
          if (handle.props.enableUnitFilter !== false && !cachedUnits) {
            params.set('include_units', '1')
          }

          let base = handle.props.searchUrl ?? '/staff/search'
          let res = await fetch(`${base}?${params.toString()}`, {
            headers: { Accept: 'application/json' },
            signal: controller.signal,
          })
          if (!res.ok) {
            throw new Error(`Search failed (${res.status})`)
          }
          let data = (await res.json()) as StaffSearchResponse
          if (controller.signal.aborted) return
          results = Array.isArray(data.items) ? data.items : []
          hasMore = Boolean(data.hasMore)
          if (Array.isArray(data.units)) {
            cachedUnits = data.units
            units = data.units
          }
          loading = false
          activeIndex = 0
          handle.update()
        } catch (err) {
          if (controller.signal.aborted) return
          loading = false
          loadError = err instanceof Error ? err.message : 'Unable to search staff directory'
          handle.update()
        }
      }

      if (immediate) {
        void execute()
      } else {
        debounceTimer = setTimeout(() => {
          void execute()
        }, 180)
      }
    }

    function openPopover() {
      if (!open) {
        open = true
        handle.update()
        void runSearch(true)
      }
    }

    function closePopover() {
      if (open) {
        open = false
        handle.update()
      }
    }

    function selectOption(opt: StaffPickerOption | null) {
      selected = opt
      query = ''
      open = false
      loadError = null
      if (inputEl) {
        inputEl.setCustomValidity('')
      }
      if (hiddenInputEl) {
        hiddenInputEl.value = opt?.id ?? ''
      }
      handle.update()

      if (handle.props.autoSubmit && opt) {
        queueMicrotask(() => {
          let form = hiddenInputEl?.form ?? rootEl?.closest('form')
          if (form instanceof HTMLFormElement) {
            if (typeof form.requestSubmit === 'function') {
              form.requestSubmit()
            } else {
              form.submit()
            }
          }
        })
      }
    }

    function beginEditing() {
      selected = null
      query = ''
      open = true
      if (hiddenInputEl) {
        hiddenInputEl.value = ''
      }
      handle.update()
      void runSearch(true)
      queueMicrotask(() => {
        inputEl?.focus()
      })
    }

    return () => {
      let {
        id,
        name,
        initialSelected,
        required,
        placeholder,
        emptyLabel,
        compact,
        enableUnitFilter = true,
        selfUserId,
        selfNote,
      } = handle.props

      // Sync if server re-rendered with a different initialSelected id.
      let propInitialId = initialSelected?.id ?? null
      if (propInitialId !== lastInitialId) {
        lastInitialId = propInitialId
        selected = initialSelected ?? null
      }

      let listboxId = `${id}-listbox`
      let availableUnits = isLocalMode() ? getLocalUnits() : units
      let showUnitFilter = enableUnitFilter && availableUnits.length > 1
      let activeOptionId =
        open && results[activeIndex] ? `${id}-opt-${activeIndex}` : undefined
      let resolvedPlaceholder =
        placeholder ??
        (emptyLabel ? `${emptyLabel} — type to search…` : 'Search name, email, office, or title…')

      return (
        <div
          mix={[
            compact ? compactRootStyle : rootStyle,
            ref((node, signal) => {
              rootEl = node instanceof HTMLDivElement ? node : null
              if (!rootEl) return
              let onPointerDown = (event: PointerEvent) => {
                if (open && event.target instanceof Node && !rootEl?.contains(event.target)) {
                  closePopover()
                }
              }
              document.addEventListener('pointerdown', onPointerDown, { signal })
            }),
          ]}
        >
          <input
            type="hidden"
            name={name}
            value={selected?.id ?? ''}
            mix={ref((node) => {
              hiddenInputEl = node instanceof HTMLInputElement ? node : null
            })}
          />

          <div mix={compact ? compactControlShellStyle : controlShellStyle}>
            {selected && !open ? (
              <div
                mix={[
                  selectedChipStyle,
                  on('click', () => {
                    beginEditing()
                  }),
                ]}
              >
                <div mix={selectedTextStyle}>
                  <div mix={selectedNameRowStyle}>
                    <span mix={selectedNameStyle}>{selected.displayName}</span>
                    {selfUserId && selected.id === selfUserId && selfNote ? (
                      <span mix={badgeStyles.warn}>{selfNote}</span>
                    ) : selected.badge ? (
                      <span mix={badgeStyles[selected.badgeTone ?? 'neutral']}>{selected.badge}</span>
                    ) : null}
                  </div>
                  {formatMeta(selected) ? (
                    <span mix={selectedMetaStyle}>{formatMeta(selected)}</span>
                  ) : null}
                </div>
                <button
                  type="button"
                  aria-label={`Clear ${selected.displayName}`}
                  title="Change or clear selection"
                  mix={[
                    iconBtnStyle,
                    on('click', (event) => {
                      event.stopPropagation()
                      if (required) {
                        beginEditing()
                      } else {
                        selectOption(null)
                      }
                    }),
                  ]}
                >
                  &times;
                </button>
              </div>
            ) : (
              <>
                <input
                  id={id}
                  type="text"
                  role="combobox"
                  aria-expanded={open ? 'true' : 'false'}
                  aria-controls={listboxId}
                  aria-autocomplete="list"
                  aria-activedescendant={activeOptionId}
                  autoComplete="off"
                  spellCheck={false}
                  required={Boolean(required && !selected)}
                  value={query}
                  placeholder={resolvedPlaceholder}
                  mix={[
                    compact ? compactSearchInputStyle : searchInputStyle,
                    ref((node) => {
                      inputEl = node instanceof HTMLInputElement ? node : null
                    }),
                    on('focus', () => {
                      openPopover()
                    }),
                    on('input', (event) => {
                      let target = event.target as HTMLInputElement
                      query = target.value
                      target.setCustomValidity('')
                      if (!open) open = true
                      handle.update()
                      void runSearch(false)
                    }),
                    on('invalid', (event) => {
                      let target = event.target as HTMLInputElement
                      if (required && !selected) {
                        target.setCustomValidity('Please select a staff member from the list.')
                      }
                    }),
                    on('keydown', (event) => {
                      if (event.key === 'ArrowDown') {
                        event.preventDefault()
                        if (!open) {
                          openPopover()
                        } else if (results.length > 0) {
                          activeIndex = (activeIndex + 1) % results.length
                          handle.update()
                        }
                      } else if (event.key === 'ArrowUp') {
                        event.preventDefault()
                        if (open && results.length > 0) {
                          activeIndex = (activeIndex - 1 + results.length) % results.length
                          handle.update()
                        }
                      } else if (event.key === 'Enter') {
                        if (open && results[activeIndex]) {
                          event.preventDefault()
                          selectOption(results[activeIndex])
                        }
                      } else if (event.key === 'Escape') {
                        if (open) {
                          event.preventDefault()
                          closePopover()
                        }
                      }
                    }),
                  ]}
                />
                {query ? (
                  <button
                    type="button"
                    aria-label="Clear search text"
                    mix={[
                      iconBtnStyle,
                      on('click', () => {
                        query = ''
                        handle.update()
                        void runSearch(true)
                        inputEl?.focus()
                      }),
                    ]}
                  >
                    &times;
                  </button>
                ) : null}
              </>
            )}
          </div>

          {open ? (
            <div mix={popoverStyle}>
              {showUnitFilter ? (
                <div mix={filterBarStyle}>
                  <span mix={filterLabelStyle}>Office</span>
                  <select
                    aria-label="Filter staff by office or organizational unit"
                    value={unitFilter}
                    mix={[
                      unitFilterSelectStyle,
                      on('change', (event) => {
                        unitFilter = (event.target as HTMLSelectElement).value
                        handle.update()
                        void runSearch(true)
                      }),
                    ]}
                  >
                    <option value="">All offices ({availableUnits.length})</option>
                    {availableUnits.map((u) => (
                      <option key={u.id} value={u.id}>
                        {u.code} — {u.name}
                      </option>
                    ))}
                  </select>
                </div>
              ) : null}

              {!required && emptyLabel ? (
                <button
                  type="button"
                  mix={[
                    optionBtnStyle,
                    !selected ? optionSelectedStyle : undefined,
                    on('mousedown', (e) => {
                      e.preventDefault()
                      selectOption(null)
                    }),
                  ]}
                >
                  <span mix={optionNameStyle}>{emptyLabel}</span>
                </button>
              ) : null}

              {loadError ? (
                <div mix={emptyStateStyle}>{loadError}</div>
              ) : loading && results.length === 0 ? (
                <div mix={emptyStateStyle}>Searching staff directory…</div>
              ) : results.length === 0 ? (
                <div mix={emptyStateStyle}>
                  No matching staff found. Try searching by name, email, or office code.
                </div>
              ) : (
                <ul id={listboxId} role="listbox" mix={listStyle}>
                  {results.map((opt, idx) => {
                    let isActive = idx === activeIndex
                    let isSelected = selected?.id === opt.id
                    let meta = formatMeta(opt)
                    let isSelf = Boolean(selfUserId && opt.id === selfUserId)
                    return (
                      <li key={opt.id} role="presentation">
                        <button
                          id={`${id}-opt-${idx}`}
                          type="button"
                          role="option"
                          aria-selected={isSelected ? 'true' : 'false'}
                          mix={[
                            optionBtnStyle,
                            isActive ? optionActiveStyle : undefined,
                            isSelected ? optionSelectedStyle : undefined,
                            on('mouseenter', () => {
                              activeIndex = idx
                              handle.update()
                            }),
                            on('mousedown', (event) => {
                              event.preventDefault()
                              selectOption(opt)
                            }),
                          ]}
                        >
                          <div mix={optionTopRowStyle}>
                            <span mix={optionNameStyle}>{opt.displayName}</span>
                            {isSelf && selfNote ? (
                              <span mix={badgeStyles.warn}>{selfNote}</span>
                            ) : opt.badge ? (
                              <span mix={badgeStyles[opt.badgeTone ?? 'neutral']}>{opt.badge}</span>
                            ) : null}
                          </div>
                          {meta ? <span mix={optionSubStyle}>{meta}</span> : null}
                          {opt.detail ? <span mix={optionDetailStyle}>{opt.detail}</span> : null}
                        </button>
                      </li>
                    )
                  })}
                </ul>
              )}

              <div mix={footerStyle}>
                <span>
                  {loading
                    ? 'Updating…'
                    : hasMore
                      ? `Showing top ${results.length} matches — type more or filter by office`
                      : `${results.length} match${results.length === 1 ? '' : 'es'}`}
                </span>
                <span>&uarr;&darr; Enter</span>
              </div>
            </div>
          ) : null}
        </div>
      )
    }
  },
)
