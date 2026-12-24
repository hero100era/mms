import { optionalNumber } from '../../validation.ts'
import { parseEnumParam } from '../../../lib/parse/tab.ts'
import { softLoadValue, formatDegradedLabels } from '../../../lib/load.ts'
import type { TrainingPathPreviewResult } from '@mms/pgrst-client'
import { createController } from 'remix/router'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'

import { routes } from '../../../routes.ts'
import { forbiddenResponse, getPgrst, render, requireRole } from '../../context.ts'
import { actionStatusFor, mutationProtocolResponse, safeActionError } from '../../errors.ts'
import { ensureText, optionalText, ValidationError } from '../../validation.ts'
import { TrainingCatalogPage, type CatalogTab } from './pages/index.tsx'

const CATALOG_ADMIN_ROLES = ['int_training', 'int_compliance', 'int_hr', 'int_sysadmin'] as const



const CATALOG_TABS: readonly CatalogTab[] = ['courses', 'modules', 'dependencies']

async function loadCatalogData(
  context: Parameters<typeof getPgrst>[0],
  previewRow?: string | null,
  previewCol?: string | null,
) {
  let client = getPgrst(context)
  let degradedLabels: string[] = []
  let [courses, modules, dependencies, rowModuleMaps, matrixRows, matrixColumns] = await Promise.all([
    softLoadValue(context, 'training_courses', () => client.select('training_courses', { order: 'active.desc,training_kind.asc,code.asc' }), [], degradedLabels),
    softLoadValue(context, 'qual_training_modules', () => client.select('qual_training_modules', { order: 'module_type.asc,code.asc' }), [], degradedLabels),
    softLoadValue(context, 'qual_training_module_dependencies', () => client.select('qual_training_module_dependencies', { order: 'module_code.asc,prerequisite_module_code.asc' }), [], degradedLabels),
    softLoadValue(context, 'qual_matrix_row_module_maps', () => client.select('qual_matrix_row_module_maps', { order: 'section.asc,row_code.asc,col_code.asc,module_code.asc' }), [], degradedLabels),
    softLoadValue(context, 'qual_matrix_rows', () => client.select('qual_matrix_rows', { active: 'eq.true', order: 'section.asc,sort_order.asc' }), [], degradedLabels),
    softLoadValue(context, 'qual_matrix_columns', () => client.select('qual_matrix_columns', { order: 'section.asc,sort_order.asc' }), [], degradedLabels),
  ])

  let pathPreview: TrainingPathPreviewResult | null = null
  if (previewRow) {
    pathPreview = await softLoadValue(
      context,
      'training_path_preview',
      () =>
        client.rpc<TrainingPathPreviewResult>('training_path_preview', {
          p_row_code: previewRow.toUpperCase(),
          p_col_code: previewCol ? previewCol.toUpperCase() : '*',
        }),
      null,
      degradedLabels,
    )
  }

  return {
    courses: courses || [],
    modules: modules || [],
    dependencies: dependencies || [],
    rowModuleMaps: rowModuleMaps || [],
    matrixRows: matrixRows || [],
    matrixColumns: matrixColumns || [],
    pathPreview,
    degradedBanner: formatDegradedLabels(degradedLabels),
  }
}

export default createController(routes.admin.trainingCatalog, {
  actions: {
    async index(context) {
      let auth = requireRole(context, CATALOG_ADMIN_ROLES)
      let url = context.url ?? new URL(context.request.url)
      let tab = parseEnumParam(url.searchParams.get('tab'), CATALOG_TABS, 'courses')
      let message = url.searchParams.get('message') ?? undefined
      let editCourseCode = url.searchParams.get('edit_course')?.trim().toUpperCase() || undefined
      let editModuleCode = url.searchParams.get('edit_module')?.trim().toUpperCase() || undefined
      let previewRow = url.searchParams.get('preview_row') ?? undefined
      let previewCol = url.searchParams.get('preview_col') ?? undefined
      let data = await loadCatalogData(context, previewRow, previewCol)

      return render(
        context,
        <TrainingCatalogPage
          csrf={getCsrfToken(context)}
          role={auth.activeRole}
          activeTab={tab}
          courses={data.courses}
          modules={data.modules}
          dependencies={data.dependencies}
          rowModuleMaps={data.rowModuleMaps}
          matrixRows={data.matrixRows}
          matrixColumns={data.matrixColumns}
          editCourseCode={editCourseCode}
          editModuleCode={editModuleCode}
          previewRow={previewRow}
          previewCol={previewCol}
          pathPreview={data.pathPreview ?? undefined}
          message={message}
        />,
      )
    },

    async courseUpsert(context) {
      let auth = requireRole(context, CATALOG_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let code = ensureText(form.get('code'), 'code')
        let title = ensureText(form.get('title'), 'title')
        let trainingKind = ensureText(form.get('training_kind'), 'training_kind')
        let deliveryMode = optionalText(form, 'delivery_mode') ?? 'classroom'
        let durationHours = optionalNumber(optionalText(form, 'duration_hours'), 'duration_hours') ?? 0
        let passingScore = optionalNumber(optionalText(form, 'passing_score'), 'passing_score')
        let validityMonthsRaw = optionalNumber(optionalText(form, 'validity_months'), 'validity_months')
        let validityMonths = validityMonthsRaw !== null ? Math.trunc(validityMonthsRaw) : null
        let description = optionalText(form, 'description')
        let active = optionalText(form, 'active') !== 'false'
        let syncModules = form.has('sync_modules') || form.has('module_codes')
        let moduleCodes = syncModules
          ? form
              .getAll('module_codes')
              .filter((v): v is string => typeof v === 'string' && v.trim().length > 0)
              .map((v) => v.trim().toUpperCase())
          : null

        await client.rpc('training_course_upsert', {
          p_code: code,
          p_title: title,
          p_training_kind: trainingKind,
          p_delivery_mode: deliveryMode,
          p_duration_hours: durationHours,
          p_passing_score: passingScore,
          p_validity_months: validityMonths,
          p_description: description,
          p_active: active,
          p_module_codes: moduleCodes,
        })

        return redirect(
          `${routes.admin.trainingCatalog.index.href()}?tab=courses&message=${encodeURIComponent(`Mandatory course ${code.toUpperCase()} saved.`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadCatalogData(context)
        return render(
          context,
          <TrainingCatalogPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="courses"
            courses={data.courses}
            modules={data.modules}
            dependencies={data.dependencies}
            rowModuleMaps={data.rowModuleMaps}
            matrixRows={data.matrixRows}
            matrixColumns={data.matrixColumns}
            error={safeActionError(error, 'Failed to save mandatory course')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async courseDelete(context) {
      let auth = requireRole(context, CATALOG_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let code = ensureText(form.get('code'), 'code').toUpperCase()
        let outcome = await client.rpc<'deleted' | 'deactivated'>('training_course_delete', { p_code: code })
        let msg =
          outcome === 'deleted'
            ? `Mandatory course ${code} deleted.`
            : `Mandatory course ${code} has historical training records — deactivated and unlinked from modules instead of hard-deleting.`
        return redirect(
          `${routes.admin.trainingCatalog.index.href()}?tab=courses&message=${encodeURIComponent(msg)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadCatalogData(context)
        return render(
          context,
          <TrainingCatalogPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="courses"
            courses={data.courses}
            modules={data.modules}
            dependencies={data.dependencies}
            rowModuleMaps={data.rowModuleMaps}
            matrixRows={data.matrixRows}
            matrixColumns={data.matrixColumns}
            error={safeActionError(error, 'Failed to delete mandatory course')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async moduleUpsert(context) {
      let auth = requireRole(context, CATALOG_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let code = ensureText(form.get('code'), 'code')
        let moduleType = (optionalText(form, 'module_type') ?? 'T').toUpperCase() as 'T' | 'P'
        if (moduleType !== 'T' && moduleType !== 'P') {
          throw new ValidationError({ module_type: 'Module type must be T or P' })
        }
        let title = ensureText(form.get('title'), 'title')
        let description = optionalText(form, 'description')
        let roCodeRef = optionalText(form, 'ro_code_ref')
        let evaluationCriteria = optionalText(form, 'evaluation_criteria')
        let isGeneral = optionalText(form, 'is_general') === 'true'
        let minPracticalRaw = optionalNumber(optionalText(form, 'min_practical_count'), 'min_practical_count')
        let minPracticalCount = moduleType === 'P' ? (minPracticalRaw !== null ? Math.trunc(minPracticalRaw) : 1) : 0
        let reason = optionalText(form, 'reason') ?? 'Updated RO Code Appendix 2 training module'

        await client.rpc('training_module_upsert', {
          p_code: code,
          p_module_type: moduleType,
          p_title: title,
          p_description: description,
          p_ro_code_ref: roCodeRef,
          p_is_general: isGeneral,
          p_min_practical_count: minPracticalCount,
          p_reason: reason,
          p_evaluation_criteria: evaluationCriteria,
        })

        return redirect(
          `${routes.admin.trainingCatalog.index.href()}?tab=modules&message=${encodeURIComponent(`RO Code module ${code.toUpperCase()} saved.`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadCatalogData(context)
        return render(
          context,
          <TrainingCatalogPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="modules"
            courses={data.courses}
            modules={data.modules}
            dependencies={data.dependencies}
            rowModuleMaps={data.rowModuleMaps}
            matrixRows={data.matrixRows}
            matrixColumns={data.matrixColumns}
            error={safeActionError(error, 'Failed to save RO Code training module')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async depUpsert(context) {
      let auth = requireRole(context, CATALOG_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let moduleCode = ensureText(form.get('module_code'), 'module_code').toUpperCase()
        let prerequisiteModuleCode = ensureText(form.get('prerequisite_module_code'), 'prerequisite_module_code').toUpperCase()
        let dependencyKind = (optionalText(form, 'dependency_kind') ?? 'strict') as 'strict' | 'recommended'
        let reason = optionalText(form, 'reason') ?? 'Updated RO Code module prerequisite'

        await client.rpc('training_module_dependency_upsert', {
          p_module_code: moduleCode,
          p_prerequisite_module_code: prerequisiteModuleCode,
          p_dependency_kind: dependencyKind,
          p_reason: reason,
        })

        return redirect(
          `${routes.admin.trainingCatalog.index.href()}?tab=dependencies&message=${encodeURIComponent(`Prerequisite ${prerequisiteModuleCode} -> ${moduleCode} saved.`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadCatalogData(context)
        return render(
          context,
          <TrainingCatalogPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="dependencies"
            courses={data.courses}
            modules={data.modules}
            dependencies={data.dependencies}
            rowModuleMaps={data.rowModuleMaps}
            matrixRows={data.matrixRows}
            matrixColumns={data.matrixColumns}
            error={safeActionError(error, 'Failed to save module prerequisite')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async depDelete(context) {
      let auth = requireRole(context, CATALOG_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let moduleCode = ensureText(form.get('module_code'), 'module_code').toUpperCase()
        let prerequisiteModuleCode = ensureText(form.get('prerequisite_module_code'), 'prerequisite_module_code').toUpperCase()
        let reason = optionalText(form, 'reason') ?? 'Removed RO Code module prerequisite'

        await client.rpc('training_module_dependency_delete', {
          p_module_code: moduleCode,
          p_prerequisite_module_code: prerequisiteModuleCode,
          p_reason: reason,
        })

        return redirect(
          `${routes.admin.trainingCatalog.index.href()}?tab=dependencies&message=${encodeURIComponent(`Removed prerequisite ${prerequisiteModuleCode} -> ${moduleCode}.`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadCatalogData(context)
        return render(
          context,
          <TrainingCatalogPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="dependencies"
            courses={data.courses}
            modules={data.modules}
            dependencies={data.dependencies}
            rowModuleMaps={data.rowModuleMaps}
            matrixRows={data.matrixRows}
            matrixColumns={data.matrixColumns}
            error={safeActionError(error, 'Failed to remove module prerequisite')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async mapUpsert(context) {
      let auth = requireRole(context, CATALOG_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowCode = ensureText(form.get('row_code'), 'row_code').toUpperCase()
        let colCode = (optionalText(form, 'col_code') ?? '*').toUpperCase()
        let moduleCode = ensureText(form.get('module_code'), 'module_code').toUpperCase()
        let reason = optionalText(form, 'reason') ?? 'Mapped qualification matrix cell to RO Code module'

        await client.rpc('training_module_row_map_upsert', {
          p_row_code: rowCode,
          p_col_code: colCode,
          p_module_code: moduleCode,
          p_reason: reason,
        })

        return redirect(
          `${routes.admin.trainingCatalog.index.href()}?tab=modules&message=${encodeURIComponent(`Mapped ${rowCode} [${colCode}] -> ${moduleCode}.`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadCatalogData(context)
        return render(
          context,
          <TrainingCatalogPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="modules"
            courses={data.courses}
            modules={data.modules}
            dependencies={data.dependencies}
            rowModuleMaps={data.rowModuleMaps}
            matrixRows={data.matrixRows}
            matrixColumns={data.matrixColumns}
            error={safeActionError(error, 'Failed to save matrix-to-module mapping')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },

    async mapDelete(context) {
      let auth = requireRole(context, CATALOG_ADMIN_ROLES)
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)

      try {
        let rowCode = ensureText(form.get('row_code'), 'row_code').toUpperCase()
        let colCode = (optionalText(form, 'col_code') ?? '*').toUpperCase()
        let moduleCode = ensureText(form.get('module_code'), 'module_code').toUpperCase()
        let reason = optionalText(form, 'reason') ?? 'Removed qualification matrix-to-module mapping'

        await client.rpc('training_module_row_map_delete', {
          p_row_code: rowCode,
          p_col_code: colCode,
          p_module_code: moduleCode,
          p_reason: reason,
        })

        return redirect(
          `${routes.admin.trainingCatalog.index.href()}?tab=modules&message=${encodeURIComponent(`Removed mapping ${rowCode} [${colCode}] -> ${moduleCode}.`)}`,
        )
      } catch (error: unknown) {
        let protocolResponse = mutationProtocolResponse(context, error, {
          privilegeResponse: () => forbiddenResponse(context, 'Forbidden'),
        })
        if (protocolResponse) return protocolResponse
        let data = await loadCatalogData(context)
        return render(
          context,
          <TrainingCatalogPage
            csrf={getCsrfToken(context)}
            role={auth.activeRole}
            activeTab="modules"
            courses={data.courses}
            modules={data.modules}
            dependencies={data.dependencies}
            rowModuleMaps={data.rowModuleMaps}
            matrixRows={data.matrixRows}
            matrixColumns={data.matrixColumns}
            error={safeActionError(error, 'Failed to remove matrix-to-module mapping')}
          />,
          { status: actionStatusFor(error) },
        )
      }
    },
  },
})
