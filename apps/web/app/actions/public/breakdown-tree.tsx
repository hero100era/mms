import { clientEntry, css, on, ref } from 'remix/component'
import type { Handle } from 'remix/component'

import {
  buildBreakdownTree,
  collectBranchIds,
  filterBreakdownTree,
  getAncestorIds,
  nodeKindTag,
  type BreakdownTreeItem,
  type BreakdownTreeNode,
  type TreeBadgeTone,
} from './breakdown-tree-utils.ts'

export type { BreakdownTreeBadge, BreakdownTreeItem, BreakdownTreeNode } from './breakdown-tree-utils.ts'

export interface BreakdownTreeProps {
  storageKey: string
  items: BreakdownTreeItem[]
  selectedId: string | null
  emptyMessage?: string
  lazyChildrenUrl?: string
  ariaLabel?: string
}

const treeContainerStyle = css({
  display: 'flex',
  flexDirection: 'column',
  gap: '0.5rem',
})

const toolbarStyle = css({
  display: 'flex',
  flexWrap: 'wrap',
  gap: '0.35rem',
  alignItems: 'center',
})

const filterInputStyle = css({
  flex: '1 1 8rem',
  minWidth: 0,
  minBlockSize: '32px',
  padding: '0.25rem 0.55rem',
  border: '1px solid var(--line-strong)',
  borderRadius: '6px',
  fontSize: '0.82rem',
  backgroundColor: 'var(--panel-subtle)',
  color: 'var(--ink)',
})

const toolbarBtnStyle = css({
  minBlockSize: '30px',
  padding: '0.2rem 0.55rem',
  borderRadius: '6px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--ink)',
  fontSize: '0.75rem',
  fontWeight: 600,
  cursor: 'pointer',
  '&:hover': { backgroundColor: 'var(--panel-subtle)' },
})

const rootListStyle = css({
  listStyle: 'none',
  margin: 0,
  padding: 0,
  display: 'flex',
  flexDirection: 'column',
  gap: '0.15rem',
})

const childListStyle = css({
  listStyle: 'none',
  margin: '0.15rem 0 0.15rem 0.7rem',
  padding: '0 0 0 0.65rem',
  borderLeft: '1px solid var(--line-strong)',
  display: 'flex',
  flexDirection: 'column',
  gap: '0.15rem',
})

const itemLiStyle = css({
  margin: 0,
  padding: 0,
})

const rowStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.25rem',
  borderRadius: '6px',
  border: '1px solid transparent',
  padding: '0.2rem 0.35rem',
  '&:hover': { backgroundColor: 'var(--panel-subtle)' },
})

const rowActiveStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.25rem',
  borderRadius: '6px',
  border: '1px solid var(--accent)',
  backgroundColor: 'var(--panel-subtle)',
  padding: '0.2rem 0.35rem',
})

const rowRemovedStyle = css({
  opacity: 0.62,
})

const toggleBtnStyle = css({
  width: '22px',
  height: '22px',
  flexShrink: 0,
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  border: 'none',
  borderRadius: '4px',
  backgroundColor: 'transparent',
  color: 'var(--muted)',
  fontSize: '0.7rem',
  cursor: 'pointer',
  padding: 0,
  '&:hover': { backgroundColor: 'var(--line)', color: 'var(--ink)' },
})

const leafSpacerStyle = css({
  width: '22px',
  height: '22px',
  flexShrink: 0,
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  color: 'var(--line-strong)',
  fontSize: '0.65rem',
})

const nodeLinkStyle = css({
  flex: '1 1 auto',
  minWidth: 0,
  display: 'flex',
  alignItems: 'center',
  justifyContent: 'space-between',
  gap: '0.4rem',
  textDecoration: 'none',
  color: 'var(--ink)',
  fontSize: '0.84rem',
  lineHeight: 1.3,
  padding: '0.15rem 0.1rem',
  '&:hover': { color: 'var(--accent)' },
})

const nodeMainStyle = css({
  display: 'flex',
  alignItems: 'center',
  gap: '0.35rem',
  minWidth: 0,
  overflow: 'hidden',
})

const codeStyle = css({
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.78rem',
  fontWeight: 600,
  flexShrink: 0,
})

const nameStyle = css({
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
})

const matchedNameStyle = css({
  overflow: 'hidden',
  textOverflow: 'ellipsis',
  whiteSpace: 'nowrap',
  fontWeight: 700,
  textDecoration: 'underline',
})

const kindTagStyle = css({
  fontFamily: 'ui-monospace, SFMono-Regular, Menlo, Monaco, Consolas, monospace',
  fontSize: '0.64rem',
  fontWeight: 700,
  letterSpacing: '0.03em',
  padding: '0.05rem 0.3rem',
  borderRadius: '4px',
  backgroundColor: 'var(--panel)',
  border: '1px solid var(--line-strong)',
  color: 'var(--muted)',
  flexShrink: 0,
})

const badgesWrapStyle = css({
  display: 'inline-flex',
  alignItems: 'center',
  gap: '0.25rem',
  flexShrink: 0,
})

const badgeBase = {
  fontSize: '0.68rem',
  fontWeight: 600,
  padding: '0.05rem 0.35rem',
  borderRadius: '999px',
  whiteSpace: 'nowrap' as const,
}

const badgeStyles: Record<TreeBadgeTone, ReturnType<typeof css>> = {
  neutral: css({ ...badgeBase, backgroundColor: 'var(--panel)', border: '1px solid var(--line-strong)', color: 'var(--muted)' }),
  info: css({ ...badgeBase, backgroundColor: 'var(--panel)', border: '1px solid var(--accent)', color: 'var(--accent)' }),
  success: css({ ...badgeBase, backgroundColor: 'var(--panel)', border: '1px solid var(--ok, #1b7f4b)', color: 'var(--ok, #1b7f4b)' }),
  warn: css({ ...badgeBase, backgroundColor: 'var(--panel)', border: '1px solid var(--warn, #b45309)', color: 'var(--warn, #b45309)' }),
  danger: css({ ...badgeBase, backgroundColor: 'var(--panel)', border: '1px solid var(--danger)', color: 'var(--danger)' }),
}

const addChildLinkStyle = css({
  width: '22px',
  height: '22px',
  flexShrink: 0,
  display: 'inline-flex',
  alignItems: 'center',
  justifyContent: 'center',
  borderRadius: '4px',
  border: '1px solid var(--line-strong)',
  backgroundColor: 'var(--panel)',
  color: 'var(--muted)',
  textDecoration: 'none',
  fontSize: '0.82rem',
  fontWeight: 700,
  '&:hover': { borderColor: 'var(--accent)', color: 'var(--accent)' },
})

const emptyStyle = css({
  color: 'var(--muted)',
  fontSize: '0.85rem',
  margin: '0.35rem 0',
})

function loadSavedExpanded(storageKey: string): Set<string> | null {
  try {
    if (typeof window === 'undefined' || !window.sessionStorage) return null
    let raw = window.sessionStorage.getItem(`mms.tree.${storageKey}`)
    if (!raw) return null
    let parsed = JSON.parse(raw)
    if (Array.isArray(parsed)) {
      return new Set(parsed.filter((v): v is string => typeof v === 'string'))
    }
  } catch {
    // Ignore storage errors (private browsing, quota, etc.)
  }
  return null
}

function saveExpanded(storageKey: string, expanded: Set<string>) {
  try {
    if (typeof window === 'undefined' || !window.sessionStorage) return
    window.sessionStorage.setItem(`mms.tree.${storageKey}`, JSON.stringify([...expanded]))
  } catch {
    // Ignore storage errors
  }
}

export const BreakdownTree = clientEntry(
  import.meta.url,
  function BreakdownTree(handle: Handle<BreakdownTreeProps>) {
    let initializedKey: string | null = null
    let expanded = new Set<string>()
    let filterQuery = ''
    let extraItems: BreakdownTreeItem[] = []
    let loadingIds = new Set<string>()
    let loadedParentIds = new Set<string>()
    let treeRootEl: HTMLUListElement | undefined

    function ensureInitialized(props: BreakdownTreeProps) {
      let key = `${props.storageKey}:${props.selectedId ?? ''}`
      if (initializedKey === key) return
      let ancestors = getAncestorIds(props.items, props.selectedId)
      if (initializedKey === null || !initializedKey.startsWith(`${props.storageKey}:`)) {
        let saved = loadSavedExpanded(props.storageKey)
        if (saved) {
          expanded = saved
        } else {
          expanded = new Set<string>()
          // Auto-expand root branches on compact trees (<= 60 items) so structure is immediately clear
          if (props.items.length <= 60) {
            for (let item of props.items) {
              if (item.parentId === null) expanded.add(item.id)
            }
          }
        }
        extraItems = []
        loadedParentIds = new Set()
      }
      for (let anc of ancestors) expanded.add(anc)
      initializedKey = key
    }

    async function maybeLoadChildren(node: BreakdownTreeNode, props: BreakdownTreeProps) {
      if (!props.lazyChildrenUrl) return
      if (!node.hasChildren || node.children.length > 0 || loadedParentIds.has(node.id) || loadingIds.has(node.id)) {
        return
      }
      loadingIds.add(node.id)
      handle.update()
      try {
        let sep = props.lazyChildrenUrl.includes('?') ? '&' : '?'
        let res = await fetch(`${props.lazyChildrenUrl}${sep}parent=${encodeURIComponent(node.id)}`, {
          headers: { Accept: 'application/json' },
        })
        if (res.ok) {
          let data = (await res.json()) as { items?: BreakdownTreeItem[] }
          if (Array.isArray(data.items) && data.items.length > 0) {
            let existing = new Set([...props.items, ...extraItems].map((i) => i.id))
            let added = data.items.filter((i) => !existing.has(i.id))
            if (added.length > 0) {
              extraItems = [...extraItems, ...added]
            }
          }
          loadedParentIds.add(node.id)
        }
      } catch {
        // Keep tree usable on transient network error
      } finally {
        loadingIds.delete(node.id)
        handle.update()
      }
    }

    function toggleNode(node: BreakdownTreeNode, props: BreakdownTreeProps) {
      if (expanded.has(node.id)) {
        expanded.delete(node.id)
      } else {
        expanded.add(node.id)
        void maybeLoadChildren(node, props)
      }
      saveExpanded(props.storageKey, expanded)
      handle.update()
    }

    function handleKeyDown(event: KeyboardEvent, props: BreakdownTreeProps) {
      if (!treeRootEl) return
      let target = event.target as HTMLElement | null
      let currentLink = target?.closest<HTMLAnchorElement>('a[data-tree-node-id]')
      if (!currentLink) return

      let visibleLinks = Array.from(treeRootEl.querySelectorAll<HTMLAnchorElement>('a[data-tree-node-id]'))
      let idx = visibleLinks.indexOf(currentLink)
      if (idx === -1) return

      if (event.key === 'ArrowDown') {
        event.preventDefault()
        visibleLinks[Math.min(visibleLinks.length - 1, idx + 1)]?.focus()
      } else if (event.key === 'ArrowUp') {
        event.preventDefault()
        visibleLinks[Math.max(0, idx - 1)]?.focus()
      } else if (event.key === 'Home') {
        event.preventDefault()
        visibleLinks[0]?.focus()
      } else if (event.key === 'End') {
        event.preventDefault()
        visibleLinks[visibleLinks.length - 1]?.focus()
      } else if (event.key === 'ArrowRight') {
        let nodeId = currentLink.dataset.treeNodeId
        let hasKids = currentLink.dataset.treeHasChildren === 'true'
        if (nodeId && hasKids && !expanded.has(nodeId)) {
          event.preventDefault()
          expanded.add(nodeId)
          saveExpanded(props.storageKey, expanded)
          handle.update()
        } else if (idx + 1 < visibleLinks.length) {
          event.preventDefault()
          visibleLinks[idx + 1]?.focus()
        }
      } else if (event.key === 'ArrowLeft') {
        let nodeId = currentLink.dataset.treeNodeId
        if (nodeId && expanded.has(nodeId)) {
          event.preventDefault()
          expanded.delete(nodeId)
          saveExpanded(props.storageKey, expanded)
          handle.update()
        } else {
          let parentLi = currentLink.closest('ul[role="group"]')?.closest('li[role="treeitem"]')
          let parentLink = parentLi?.querySelector<HTMLAnchorElement>(':scope > div a[data-tree-node-id]')
          if (parentLink) {
            event.preventDefault()
            parentLink.focus()
          }
        }
      }
    }

    return () => {
      let props = handle.props
      ensureInitialized(props)

      let mergedItems = extraItems.length > 0 ? [...props.items, ...extraItems] : props.items
      let fullTree = buildBreakdownTree(mergedItems)
      let filtered = filterBreakdownTree(fullTree, filterQuery)
      let effectiveExpanded = filterQuery.trim() ? filtered.expandedIds : expanded
      let branchIds = collectBranchIds(fullTree)

      let renderNodes = (nodes: BreakdownTreeNode[], isRoot: boolean) => (
        <ul
          role={isRoot ? 'tree' : 'group'}
          aria-label={isRoot ? (props.ariaLabel ?? 'Breakdown hierarchy') : undefined}
          mix={
            isRoot
              ? [
                  rootListStyle,
                  ref((el) => {
                    if (el instanceof HTMLUListElement) treeRootEl = el
                  }),
                  on('keydown', (e) => handleKeyDown(e, props)),
                ]
              : childListStyle
          }
        >
          {nodes.map((node) => {
            let isBranch = node.children.length > 0 || Boolean(node.hasChildren)
            let isOpen = isBranch && effectiveExpanded.has(node.id)
            let isSelected = props.selectedId === node.id
            let isMatched = filtered.matchedIds.has(node.id)
            let isLoading = loadingIds.has(node.id)
            let rowMix =
              node.status === 'removed'
                ? [isSelected ? rowActiveStyle : rowStyle, rowRemovedStyle]
                : isSelected
                  ? rowActiveStyle
                  : rowStyle

            return (
              <li
                key={node.id}
                role="treeitem"
                aria-expanded={isBranch ? isOpen : undefined}
                aria-selected={isSelected ? 'true' : 'false'}
                mix={itemLiStyle}
              >
                <div mix={rowMix}>
                  {isBranch ? (
                    <button
                      type="button"
                      aria-label={isOpen ? `Collapse ${node.name}` : `Expand ${node.name}`}
                      mix={[
                        toggleBtnStyle,
                        on('click', () => toggleNode(node, props)),
                      ]}
                    >
                      {isLoading ? '…' : isOpen ? '▾' : '▸'}
                    </button>
                  ) : (
                    <span aria-hidden="true" mix={leafSpacerStyle}>•</span>
                  )}

                  <a
                    href={node.href}
                    data-tree-node-id={node.id}
                    data-tree-has-children={isBranch ? 'true' : 'false'}
                    aria-current={isSelected ? 'true' : undefined}
                    mix={nodeLinkStyle}
                  >
                    <span mix={nodeMainStyle}>
                      <span mix={kindTagStyle} title={node.kindLabel ?? node.kind}>
                        {nodeKindTag(node.kind)}
                      </span>
                      <span mix={codeStyle}>{node.code}</span>
                      <span mix={isMatched ? matchedNameStyle : nameStyle} title={node.name}>
                        {node.name}
                      </span>
                    </span>

                    {node.badges && node.badges.length > 0 ? (
                      <span mix={badgesWrapStyle}>
                        {node.badges.map((b, i) => (
                          <span key={`${node.id}-b-${i}`} mix={badgeStyles[b.tone]} title={b.title}>
                            {b.label}
                          </span>
                        ))}
                      </span>
                    ) : null}
                  </a>

                  {node.addChildHref ? (
                    <a
                      href={node.addChildHref}
                      title={`Add child under ${node.code}`}
                      aria-label={`Add child under ${node.name}`}
                      mix={addChildLinkStyle}
                    >
                      +
                    </a>
                  ) : null}
                </div>

                {isOpen && node.children.length > 0 ? renderNodes(node.children, false) : null}
              </li>
            )
          })}
        </ul>
      )

      return (
        <div mix={treeContainerStyle}>
          {mergedItems.length > 0 ? (
            <div mix={toolbarStyle}>
              <input
                type="search"
                value={filterQuery}
                placeholder="Filter tree…"
                aria-label="Filter breakdown tree"
                mix={[
                  filterInputStyle,
                  on('input', (e) => {
                    filterQuery = (e.currentTarget as HTMLInputElement).value
                    handle.update()
                  }),
                ]}
              />
              {branchIds.length > 0 ? (
                <>
                  <button
                    type="button"
                    mix={[
                      toolbarBtnStyle,
                      on('click', () => {
                        expanded = new Set(branchIds)
                        saveExpanded(props.storageKey, expanded)
                        handle.update()
                      }),
                    ]}
                  >
                    Expand all
                  </button>
                  <button
                    type="button"
                    mix={[
                      toolbarBtnStyle,
                      on('click', () => {
                        expanded = new Set()
                        saveExpanded(props.storageKey, expanded)
                        handle.update()
                      }),
                    ]}
                  >
                    Collapse
                  </button>
                </>
              ) : null}
            </div>
          ) : null}

          {filtered.nodes.length === 0 ? (
            <p mix={emptyStyle}>
              {filterQuery.trim()
                ? `No nodes match "${filterQuery.trim()}".`
                : (props.emptyMessage ?? 'No breakdown nodes yet.')}
            </p>
          ) : (
            renderNodes(filtered.nodes, true)
          )}
        </div>
      )
    }
  },
)
