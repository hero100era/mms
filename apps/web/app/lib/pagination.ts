export const PAGE_SIZE_OPTIONS = [20, 50, 100] as const
export type PageSizeOption = (typeof PAGE_SIZE_OPTIONS)[number]
export const DEFAULT_PAGE_SIZE: PageSizeOption = 20

const MAX_PAGE = 10_000
const TRANSIENT_QUERY_KEYS = new Set(['message', 'error', 'notice'])

export type PaginationParams = {
  page: number
  pageSize: number
  limit: number
  offset: number
}

export type PaginationState = {
  page: number
  pageSize: number
  total: number
  totalPages: number
  startItem: number
  endItem: number
  hasPrev: boolean
  hasNext: boolean
}

export type ParsePaginationOptions = {
  defaultPageSize?: number
  allowedPageSizes?: readonly number[]
}

export function parsePaginationParams(
  searchParams: URLSearchParams,
  options: ParsePaginationOptions = {},
): PaginationParams {
  let allowed = options.allowedPageSizes ?? PAGE_SIZE_OPTIONS
  let defaultSize = options.defaultPageSize ?? DEFAULT_PAGE_SIZE

  let rawPage = searchParams.get('page')
  let parsedPage = rawPage !== null ? Number.parseInt(rawPage, 10) : 1
  let page = Number.isFinite(parsedPage) && parsedPage >= 1 ? Math.min(parsedPage, MAX_PAGE) : 1

  let rawSize = searchParams.get('page_size')
  let parsedSize = rawSize !== null ? Number.parseInt(rawSize, 10) : NaN
  let pageSize = allowed.includes(parsedSize) ? parsedSize : defaultSize

  return {
    page,
    pageSize,
    limit: pageSize,
    offset: (page - 1) * pageSize,
  }
}

export function buildPaginationState(
  total: number,
  page: number,
  pageSize: number,
): PaginationState {
  let safeTotal = Number.isFinite(total) && total > 0 ? Math.trunc(total) : 0
  let safePageSize = Number.isFinite(pageSize) && pageSize >= 1 ? Math.trunc(pageSize) : DEFAULT_PAGE_SIZE
  let safePage = Number.isFinite(page) && page >= 1 ? Math.trunc(page) : 1
  let totalPages = Math.max(1, Math.ceil(safeTotal / safePageSize))
  let offset = (safePage - 1) * safePageSize

  let startItem = safeTotal > 0 && offset < safeTotal ? offset + 1 : 0
  let endItem = startItem > 0 ? Math.min(offset + safePageSize, safeTotal) : 0

  return {
    page: safePage,
    pageSize: safePageSize,
    total: safeTotal,
    totalPages,
    startItem,
    endItem,
    hasPrev: safePage > 1,
    hasNext: safePage < totalPages,
  }
}

export function sliceForPage<T>(
  items: readonly T[],
  page: number,
  pageSize: number,
): { items: T[]; pagination: PaginationState } {
  let pagination = buildPaginationState(items.length, page, pageSize)
  let offset = (pagination.page - 1) * pagination.pageSize
  return {
    items: items.slice(offset, offset + pagination.pageSize),
    pagination,
  }
}

export function getVisiblePages(
  currentPage: number,
  totalPages: number,
): Array<number | 'ellipsis'> {
  if (totalPages <= 1) return [1]
  if (totalPages <= 7) {
    return Array.from({ length: totalPages }, (_, i) => i + 1)
  }

  let clamped = Math.max(1, Math.min(currentPage, totalPages))
  let windowStart = Math.max(2, clamped - 1)
  let windowEnd = Math.min(totalPages - 1, clamped + 1)

  if (clamped <= 3) {
    windowStart = 2
    windowEnd = 4
  } else if (clamped >= totalPages - 2) {
    windowStart = totalPages - 3
    windowEnd = totalPages - 1
  }

  let pages: Array<number | 'ellipsis'> = [1]
  if (windowStart === 3) {
    pages.push(2)
  } else if (windowStart > 3) {
    pages.push('ellipsis')
  }

  for (let p = windowStart; p <= windowEnd; p++) {
    pages.push(p)
  }

  if (windowEnd === totalPages - 2) {
    pages.push(totalPages - 1)
  } else if (windowEnd < totalPages - 2) {
    pages.push('ellipsis')
  }

  pages.push(totalPages)
  return pages
}

export function buildPageHref(
  basePath: string,
  query: URLSearchParams | Record<string, string | undefined> | undefined,
  nextPage: number,
  nextPageSize?: number,
  defaultPageSize: number = DEFAULT_PAGE_SIZE,
): string {
  let sp = new URLSearchParams()
  if (query instanceof URLSearchParams) {
    for (let [k, v] of query.entries()) {
      if (k === 'page' || k === 'page_size' || TRANSIENT_QUERY_KEYS.has(k)) continue
      if (v !== '') sp.append(k, v)
    }
  } else if (query) {
    for (let [k, v] of Object.entries(query)) {
      if (k === 'page' || k === 'page_size' || TRANSIENT_QUERY_KEYS.has(k)) continue
      if (v !== undefined && v !== '') sp.set(k, v)
    }
  }

  if (nextPage > 1) {
    sp.set('page', String(nextPage))
  }
  if (nextPageSize !== undefined && nextPageSize !== defaultPageSize) {
    sp.set('page_size', String(nextPageSize))
  }

  let qs = sp.toString()
  return qs ? `${basePath}?${qs}` : basePath
}
