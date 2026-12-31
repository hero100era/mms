import { describe, it } from 'remix/test'
import assert from 'node:assert/strict'

import {
  buildPageHref,
  buildPaginationState,
  DEFAULT_PAGE_SIZE,
  getVisiblePages,
  parsePaginationParams,
  sliceForPage,
} from './pagination.ts'

describe('pagination helpers', () => {
  it('parsePaginationParams defaults to page 1 and page_size 20', () => {
    assert.deepEqual(parsePaginationParams(new URLSearchParams()), {
      page: 1,
      pageSize: DEFAULT_PAGE_SIZE,
      limit: 20,
      offset: 0,
    })
  })

  it('parsePaginationParams parses valid page and allowed page_size values', () => {
    assert.deepEqual(parsePaginationParams(new URLSearchParams('page=3&page_size=50')), {
      page: 3,
      pageSize: 50,
      limit: 50,
      offset: 100,
    })
    assert.deepEqual(parsePaginationParams(new URLSearchParams('page=2&page_size=100')), {
      page: 2,
      pageSize: 100,
      limit: 100,
      offset: 100,
    })
  })

  it('parsePaginationParams rejects invalid or unsupported page and page_size', () => {
    assert.deepEqual(parsePaginationParams(new URLSearchParams('page=0&page_size=37')), {
      page: 1,
      pageSize: 20,
      limit: 20,
      offset: 0,
    })
    assert.deepEqual(parsePaginationParams(new URLSearchParams('page=-5&page_size=999')), {
      page: 1,
      pageSize: 20,
      limit: 20,
      offset: 0,
    })
    assert.deepEqual(parsePaginationParams(new URLSearchParams('page=abc&page_size=foo')), {
      page: 1,
      pageSize: 20,
      limit: 20,
      offset: 0,
    })
  })

  it('buildPaginationState computes exact bounds, totals, and navigation flags', () => {
    assert.deepEqual(buildPaginationState(53, 1, 20), {
      page: 1,
      pageSize: 20,
      total: 53,
      totalPages: 3,
      startItem: 1,
      endItem: 20,
      hasPrev: false,
      hasNext: true,
    })

    assert.deepEqual(buildPaginationState(53, 3, 20), {
      page: 3,
      pageSize: 20,
      total: 53,
      totalPages: 3,
      startItem: 41,
      endItem: 53,
      hasPrev: true,
      hasNext: false,
    })

    assert.deepEqual(buildPaginationState(0, 1, 20), {
      page: 1,
      pageSize: 20,
      total: 0,
      totalPages: 1,
      startItem: 0,
      endItem: 0,
      hasPrev: false,
      hasNext: false,
    })

    // Page past end
    assert.deepEqual(buildPaginationState(15, 3, 20), {
      page: 3,
      pageSize: 20,
      total: 15,
      totalPages: 1,
      startItem: 0,
      endItem: 0,
      hasPrev: true,
      hasNext: false,
    })
  })

  it('sliceForPage slices array and returns matching pagination metadata', () => {
    let rows = Array.from({ length: 45 }, (_, i) => i + 1)
    let page2 = sliceForPage(rows, 2, 20)
    assert.equal(page2.items.length, 20)
    assert.equal(page2.items[0], 21)
    assert.equal(page2.items[19], 40)
    assert.equal(page2.pagination.total, 45)
    assert.equal(page2.pagination.totalPages, 3)
    assert.equal(page2.pagination.startItem, 21)
    assert.equal(page2.pagination.endItem, 40)
  })

  it('getVisiblePages renders full list for <= 7 pages and ellipses for larger counts', () => {
    assert.deepEqual(getVisiblePages(1, 5), [1, 2, 3, 4, 5])
    assert.deepEqual(getVisiblePages(1, 12), [1, 2, 3, 4, 'ellipsis', 12])
    assert.deepEqual(getVisiblePages(6, 12), [1, 'ellipsis', 5, 6, 7, 'ellipsis', 12])
    assert.deepEqual(getVisiblePages(12, 12), [1, 'ellipsis', 9, 10, 11, 12])
    assert.deepEqual(getVisiblePages(4, 12), [1, 2, 3, 4, 5, 'ellipsis', 12])
  })

  it('buildPageHref preserves active filters, strips flash params, and omits default page/size', () => {
    assert.equal(
      buildPageHref('/ships', { q: 'atlas', status: 'in_service', message: 'ok' }, 1, 20),
      '/ships?q=atlas&status=in_service',
    )
    assert.equal(
      buildPageHref('/ships', { q: 'atlas', status: 'in_service' }, 2, 50),
      '/ships?q=atlas&status=in_service&page=2&page_size=50',
    )
    assert.equal(
      buildPageHref('/ships', new URLSearchParams('q=atlas&page=3&notice=saved&page_size=100'), 1, 50),
      '/ships?q=atlas&page_size=50',
    )
    assert.equal(buildPageHref('/requests', undefined, 1, 20), '/requests')
  })
})
