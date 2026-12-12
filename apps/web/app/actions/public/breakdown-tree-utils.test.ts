import * as assert from 'remix/assert'
import { describe, it } from 'remix/test'

import {
  buildBreakdownTree,
  collectBranchIds,
  filterBreakdownTree,
  getAncestorIds,
  nodeKindTag,
  type BreakdownTreeItem,
} from './breakdown-tree-utils.ts'

describe('breakdown-tree-utils', () => {
  const sampleItems: BreakdownTreeItem[] = [
    { id: '2', parentId: '1', code: 'ME', name: 'Main Engine', kind: 'equipment', href: '#2', sortOrder: 20 },
    { id: '1', parentId: null, code: 'MACH', name: 'Machinery', kind: 'system', href: '#1', sortOrder: 10 },
    { id: '3', parentId: '1', code: 'DG-01', name: 'Diesel Generator 1', kind: 'equipment', href: '#3', sortOrder: 10 },
    { id: '4', parentId: '2', code: 'TC-01', name: 'Turbocharger', kind: 'component', href: '#4', sortOrder: 5 },
    { id: '5', parentId: null, code: 'HULL', name: 'Hull & Spaces', kind: 'system', href: '#5', sortOrder: 5 },
    { id: '6', parentId: 'missing-parent', code: 'ORPHAN', name: 'Orphan Node', kind: 'equipment', href: '#6', sortOrder: 30 },
  ]

  it('builds a deterministic nested tree sorted by sortOrder then code and promotes orphans to root', () => {
    let tree = buildBreakdownTree(sampleItems)
    assert.equal(tree.length, 3)
    assert.equal(tree[0]!.code, 'HULL')
    assert.equal(tree[1]!.code, 'MACH')
    assert.equal(tree[2]!.code, 'ORPHAN')

    let mach = tree[1]!
    assert.equal(mach.depth, 0)
    assert.equal(mach.children.length, 2)
    assert.equal(mach.children[0]!.code, 'DG-01')
    assert.equal(mach.children[1]!.code, 'ME')
    assert.equal(mach.children[1]!.depth, 1)
    assert.equal(mach.children[1]!.children[0]!.code, 'TC-01')
    assert.equal(mach.children[1]!.children[0]!.depth, 2)
  })

  it('computes ancestor IDs bottom-up and guards against cycles', () => {
    let ancestors = getAncestorIds(sampleItems, '4')
    assert.deepEqual(ancestors, ['2', '1'])

    let cyclic: BreakdownTreeItem[] = [
      { id: 'a', parentId: 'b', code: 'A', name: 'A', kind: 'system', href: '#a' },
      { id: 'b', parentId: 'a', code: 'B', name: 'B', kind: 'system', href: '#b' },
    ]
    assert.deepEqual(getAncestorIds(cyclic, 'a'), ['b'])
  })

  it('collects branch IDs and filters tree while preserving ancestor chains', () => {
    let tree = buildBreakdownTree(sampleItems)
    assert.deepEqual(collectBranchIds(tree), ['1', '2'])

    let filtered = filterBreakdownTree(tree, 'turbo')
    assert.equal(filtered.nodes.length, 1)
    assert.equal(filtered.nodes[0]!.code, 'MACH')
    assert.equal(filtered.nodes[0]!.children.length, 1)
    assert.equal(filtered.nodes[0]!.children[0]!.code, 'ME')
    assert.equal(filtered.nodes[0]!.children[0]!.children[0]!.code, 'TC-01')
    assert.ok(filtered.matchedIds.has('4'))
    assert.ok(filtered.expandedIds.has('1'))
    assert.ok(filtered.expandedIds.has('2'))
  })

  it('maps node kinds to concise 3-letter tags', () => {
    assert.equal(nodeKindTag('system'), 'SYS')
    assert.equal(nodeKindTag('subsystem'), 'SUB')
    assert.equal(nodeKindTag('equipment'), 'EQP')
    assert.equal(nodeKindTag('space'), 'SPC')
    assert.equal(nodeKindTag('structural_group'), 'STR')
    assert.equal(nodeKindTag('component'), 'CMP')
  })
})
