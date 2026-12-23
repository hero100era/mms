import { clientEntry, css, ref } from 'remix/component'
import type { Handle } from 'remix/component'

export interface DropdownMenuItem {
  label: string
  href?: string
  postAction?: string
  csrf?: string
  title?: string
  active?: boolean
  badge?: string
  badgeTone?: 'count' | 'info' | 'warn'
}

export interface DropdownMenuGroup {
  label: string
  items: DropdownMenuItem[]
}

export interface DropdownMenuProps {
  label: string
  ariaLabel: string
  groups: DropdownMenuGroup[]
}

const dropdownRootStyle = css({
  position: 'relative',
  display: 'inline-block',
  // Pure-CSS click-outside backdrop on the open <summary>: clicking anywhere
  // outside the z-index:40 menu hits summary::before and natively toggles
  // <details> closed, even before or without client hydration.
  '&[open] > summary::before': {
    content: "''",
    position: 'fixed',
    inset: 0,
    zIndex: 39,
    backgroundColor: 'transparent',
    cursor: 'default',
  },
})

const dropdownTriggerStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.4rem',
  minBlockSize: '38px',
  padding: '0.48rem 0.9rem',
  borderRadius: '8px',
  border: '1px solid var(--line-strong, var(--line))',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.88rem',
  fontWeight: 600,
  cursor: 'pointer',
  listStyle: 'none',
  userSelect: 'none',
  '&::-webkit-details-marker': { display: 'none' },
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const dropdownMenuStyle = css({
  position: 'absolute',
  right: 0,
  top: 'calc(100% + 0.4rem)',
  zIndex: 40,
  minWidth: '17.5rem',
  maxWidth: '21rem',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line-strong, var(--line))',
  borderRadius: '10px',
  boxShadow: '0 14px 36px rgba(15, 23, 42, 0.18)',
  padding: '0.45rem 0',
})

const dropdownGroupLabelStyle = css({
  padding: '0.45rem 0.9rem 0.2rem',
  fontSize: '0.72rem',
  fontWeight: 700,
  textTransform: 'uppercase',
  letterSpacing: '0.05em',
  color: 'var(--muted)',
})

const dropdownDividerStyle = css({
  height: '1px',
  backgroundColor: 'var(--line)',
  margin: '0.35rem 0',
})

const inlineFormStyle = css({
  display: 'block',
  margin: 0,
})

const dropdownItemStyle = css({
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.6rem',
  width: '100%',
  boxSizing: 'border-box',
  padding: '0.48rem 0.9rem',
  color: 'var(--ink)',
  textDecoration: 'none',
  fontSize: '0.86rem',
  fontWeight: 500,
  backgroundColor: 'transparent',
  border: 'none',
  fontFamily: 'inherit',
  textAlign: 'left',
  cursor: 'pointer',
  '&:hover': { backgroundColor: 'var(--row-hover)' },
})

const dropdownItemActiveStyle = css({
  backgroundColor: 'var(--panel-subtle)',
  fontWeight: 700,
  color: 'var(--accent)',
})

const countPillStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  minWidth: '1.35rem',
  padding: '0.08rem 0.42rem',
  borderRadius: '999px',
  backgroundColor: 'var(--panel-subtle)',
  border: '1px solid var(--line)',
  color: 'var(--muted)',
  fontSize: '0.74rem',
  fontWeight: 600,
  fontVariantNumeric: 'tabular-nums',
})

const infoBadgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.08rem 0.45rem',
  borderRadius: '999px',
  backgroundColor: 'rgba(37, 99, 235, 0.12)',
  color: 'var(--accent)',
  fontSize: '0.74rem',
  fontWeight: 600,
})

const warnBadgeStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  padding: '0.08rem 0.45rem',
  borderRadius: '999px',
  backgroundColor: 'rgba(217, 119, 6, 0.14)',
  color: 'var(--warn, #b45309)',
  fontSize: '0.74rem',
  fontWeight: 600,
})

export const DropdownMenu = clientEntry(
  import.meta.url,
  function DropdownMenu(handle: Handle<DropdownMenuProps>) {
    return () => {
      let { label, ariaLabel, groups } = handle.props
      let visibleGroups = groups.filter((g) => g.items.length > 0)

      return (
        <details
          mix={[
            dropdownRootStyle,
            ref((node, signal) => {
              if (!(node instanceof HTMLDetailsElement)) return

              let handleOutsidePointer = (event: PointerEvent) => {
                if (node.open && event.target instanceof Node && !node.contains(event.target)) {
                  node.open = false
                }
              }

              let handleKeyDown = (event: KeyboardEvent) => {
                if (node.open && event.key === 'Escape') {
                  node.open = false
                  node.querySelector('summary')?.focus()
                }
              }

              let handleFocusIn = (event: FocusEvent) => {
                if (node.open && event.target instanceof Node && !node.contains(event.target)) {
                  node.open = false
                }
              }

              document.addEventListener('pointerdown', handleOutsidePointer, { signal })
              document.addEventListener('keydown', handleKeyDown, { signal })
              document.addEventListener('focusin', handleFocusIn, { signal })
            }),
          ]}
        >
          <summary mix={dropdownTriggerStyle}>
            <span>{label}</span>
            <span aria-hidden="true">&#9662;</span>
          </summary>
          <div role="menu" aria-label={ariaLabel} mix={dropdownMenuStyle}>
            {visibleGroups.map((group, groupIdx) => (
              <div key={group.label}>
                {groupIdx > 0 ? <div mix={dropdownDividerStyle} /> : null}
                <div mix={dropdownGroupLabelStyle}>{group.label}</div>
                {group.items.map((item) => {
                  let badgeEl = item.badge ? (
                    <span
                      mix={
                        item.badgeTone === 'warn'
                          ? warnBadgeStyle
                          : item.badgeTone === 'info'
                            ? infoBadgeStyle
                            : countPillStyle
                      }
                    >
                      {item.badge}
                    </span>
                  ) : null

                  if (item.postAction) {
                    return (
                      <form
                        key={`${group.label}-${item.label}`}
                        method="post"
                        action={item.postAction}
                        mix={inlineFormStyle}
                      >
                        {item.csrf ? <input type="hidden" name="_csrf" value={item.csrf} /> : null}
                        <button type="submit" role="menuitem" mix={dropdownItemStyle} title={item.title}>
                          <span>{item.label}</span>
                          {badgeEl}
                        </button>
                      </form>
                    )
                  }

                  return (
                    <a
                      key={`${group.label}-${item.label}`}
                      role="menuitem"
                      href={item.href ?? '#'}
                      title={item.title}
                      mix={item.active ? [dropdownItemStyle, dropdownItemActiveStyle] : dropdownItemStyle}
                    >
                      <span>{item.label}</span>
                      {badgeEl}
                    </a>
                  )
                })}
              </div>
            ))}
          </div>
        </details>
      )
    }
  },
)
