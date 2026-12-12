export type TreeBadgeTone = 'neutral' | 'warn' | 'danger' | 'info' | 'success'

export interface BreakdownTreeBadge {
  label: string
  tone: TreeBadgeTone
  title?: string
}

export interface BreakdownTreeItem {
  id: string
  parentId: string | null
  code: string
  name: string
  kind: string
  kindLabel?: string
  status?: 'active' | 'removed'
  href: string
  addChildHref?: string
  sortOrder?: number
  hasChildren?: boolean
  badges?: BreakdownTreeBadge[]
}

export interface BreakdownTreeNode extends BreakdownTreeItem {
  depth: number
  children: BreakdownTreeNode[]
}

export interface FilteredTreeResult {
  nodes: BreakdownTreeNode[]
  matchedIds: Set<string>
  expandedIds: Set<string>
}

function compareTreeItems(a: BreakdownTreeItem, b: BreakdownTreeItem): number {
  let sa = a.sortOrder ?? 0
  let sb = b.sortOrder ?? 0
  if (sa !== sb) return sa - sb
  return a.code.localeCompare(b.code, undefined, { numeric: true, sensitivity: 'base' })
}

/**
 * Converts a flat list of breakdown items into a deterministic nested tree.
 * Items whose parentId is missing or self-referential are promoted to root.
 */
export function buildBreakdownTree(items: BreakdownTreeItem[]): BreakdownTreeNode[] {
  let byId = new Map<string, BreakdownTreeNode>()
  for (let item of items) {
    byId.set(item.id, { ...item, depth: 0, children: [] })
  }

  let roots: BreakdownTreeNode[] = []
  for (let item of items) {
    let node = byId.get(item.id)!
    let parent =
      item.parentId && item.parentId !== item.id ? byId.get(item.parentId) : undefined
    if (parent) {
      parent.children.push(node)
    } else {
      roots.push(node)
    }
  }

  let assignDepthAndSort = (list: BreakdownTreeNode[], depth: number, seen: Set<string>) => {
    list.sort(compareTreeItems)
    for (let n of list) {
      n.depth = depth
      if (seen.has(n.id)) {
        n.children = []
        continue
      }
      seen.add(n.id)
      assignDepthAndSort(n.children, depth + 1, seen)
      seen.delete(n.id)
    }
  }

  assignDepthAndSort(roots, 0, new Set())
  return roots
}

/**
 * Returns ancestor IDs (nearest parent first) for the given node ID, guarded against cycles.
 */
export function getAncestorIds(items: BreakdownTreeItem[], selectedId: string | null): string[] {
  if (!selectedId) return []
  let parentById = new Map<string, string | null>()
  for (let item of items) {
    parentById.set(item.id, item.parentId)
  }
  let ancestors: string[] = []
  let seen = new Set<string>([selectedId])
  let cur = parentById.get(selectedId) ?? null
  while (cur && !seen.has(cur)) {
    ancestors.push(cur)
    seen.add(cur)
    cur = parentById.get(cur) ?? null
  }
  return ancestors
}

/**
 * Collects all branch node IDs (nodes with children or lazy-loadable children).
 */
export function collectBranchIds(tree: BreakdownTreeNode[]): string[] {
  let ids: string[] = []
  let walk = (list: BreakdownTreeNode[]) => {
    for (let n of list) {
      if (n.children.length > 0 || n.hasChildren) {
        ids.push(n.id)
      }
      if (n.children.length > 0) walk(n.children)
    }
  }
  walk(tree)
  return ids
}

/**
 * Filters a nested tree by substring match on code, name, or kindLabel,
 * keeping matching nodes and their full ancestor paths.
 */
export function filterBreakdownTree(
  tree: BreakdownTreeNode[],
  rawQuery: string,
): FilteredTreeResult {
  let q = rawQuery.trim().toLowerCase()
  let matchedIds = new Set<string>()
  let expandedIds = new Set<string>()

  if (!q) {
    return { nodes: tree, matchedIds, expandedIds }
  }

  let filterList = (list: BreakdownTreeNode[]): BreakdownTreeNode[] => {
    let out: BreakdownTreeNode[] = []
    for (let n of list) {
      let selfMatch =
        n.code.toLowerCase().includes(q) ||
        n.name.toLowerCase().includes(q) ||
        (n.kindLabel?.toLowerCase().includes(q) ?? false)
      let filteredChildren = filterList(n.children)
      if (selfMatch) matchedIds.add(n.id)
      if (filteredChildren.length > 0) expandedIds.add(n.id)
      if (selfMatch || filteredChildren.length > 0) {
        out.push({ ...n, children: filteredChildren })
      }
    }
    return out
  }

  return { nodes: filterList(tree), matchedIds, expandedIds }
}

/**
 * Short 3-letter visual tag for breakdown node kinds.
 */
export function nodeKindTag(kind: string): string {
  switch (kind) {
    case 'system':
      return 'SYS'
    case 'subsystem':
      return 'SUB'
    case 'equipment':
      return 'EQP'
    case 'space':
      return 'SPC'
    case 'structural_group':
      return 'STR'
    case 'component':
      return 'CMP'
    default:
      return kind.slice(0, 3).toUpperCase() || 'NOD'
  }
}
