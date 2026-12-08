import { createController } from 'remix/router'
import { routes } from '../../routes.ts'
import { getCsrfToken } from 'remix/middleware/csrf'
import { redirect } from 'remix/response/redirect'
import { getAuth, getPgrst, getSession, render, requireAuth, forbiddenResponse } from '../context.ts'
import { entraConfigured, entraLogoutUrl, getAppBaseUrl } from '../../auth/entra.ts'
import { googleConfigured } from '../../auth/google.ts'
import { dummyVerifyPassword, hashPassword, validatePassword, verifyPassword, validateToken } from '../../auth/password.ts'
import { isThrottled, passwordLookup, recordAttempt, requestPasswordReset, revokeAllSessions, revokeSession, setPassword, setSessionRole, userIdentities, userRoles, userSessions } from '../../auth/service.ts'
import { devMailbox } from '../../jobs/dev-mailbox.ts'
import { clientIp } from '../../middleware/request-context.ts'
import { ChooseRolePage, DevLoginPage, ForgotPasswordPage, LoginPage, NoAccessPage, ProfilePage, ResetPasswordPage } from '../auth-pages.tsx'
import { HomePage } from '../home-page.tsx'
import { devEnabled, parseUuidOrNull, safeReturnTo } from '../utils.ts'
import { actionProblemResponse, isJsonOrProblemRequest } from '../errors.ts'
import { isDevLoginAllowed, isProductionEnv } from '../../auth/dev-stub.ts'
import { ensureText, optionalText, requireText, validateEmail } from '../validation.ts'
import { DEV_PERSONAS, findDevPersona } from '../../auth/dev-personas.ts'
import { authenticateDevPersona } from './dev-auth.ts'

export default createController(routes.session, {
  actions: {
    home(context) {
      let auth = getAuth(context)
      return render(context, <HomePage auth={auth} csrf={getCsrfToken(context)} />)
    },

    login(context) {
      let message =
        context.url.searchParams.get('reset') === 'success'
          ? 'Password reset successfully. Please sign in with your new password.'
          : undefined
      return render(
        context,
        <LoginPage
          csrf={getCsrfToken(context)}
          entraEnabled={entraConfigured()}
          googleEnabled={googleConfigured()}
          devEnabled={isDevLoginAllowed()}
          message={message}
        />,
      )
    },
    devLogin(context) {
      if (!isDevLoginAllowed()) return new Response('Not Found', { status: 404 })
      let returnTo = context.url.searchParams.get('returnTo') ?? undefined
      return render(
        context,
        <DevLoginPage
          csrf={getCsrfToken(context)}
          personas={DEV_PERSONAS}
          returnTo={returnTo}
        />,
      )
    },
    async devLoginSubmit(context) {
      if (!isDevLoginAllowed()) return new Response('Not Found', { status: 404 })
      let form = (await context.get(FormData)) as FormData
      let personaKey = optionalText(form, 'personaKey') ?? ''
      let persona = findDevPersona(personaKey)
      if (!persona) {
        return render(
          context,
          <DevLoginPage
            csrf={getCsrfToken(context)}
            personas={DEV_PERSONAS}
            error="Unknown test persona."
          />,
          { status: 422 },
        )
      }
      let returnTo = optionalText(form, 'returnTo') ?? ''
      return authenticateDevPersona(context, persona, returnTo)
    },
    async loginPassword(context) {
      let form = (await context.get(FormData)) as FormData
      let email = ''
      let password = ''
      try {
        email = requireText(form, 'email').toLowerCase()
        password = requireText(form, 'password')
      } catch (err) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, err)
        }
        return render(
          context,
          <LoginPage
            csrf={getCsrfToken(context)}
            entraEnabled={entraConfigured()}
            googleEnabled={googleConfigured()}
            devEnabled={isDevLoginAllowed()}
            error="Please enter both email and password."
          />,
          { status: 422 },
        )
      }
      let ip = clientIp(context)
      let ua = context.request.headers.get('user-agent') ?? 'unknown'

      if (await isThrottled(email, ip)) {
        return render(
          context,
          <LoginPage
            csrf={getCsrfToken(context)}
            entraEnabled={entraConfigured()}
            googleEnabled={googleConfigured()}
            devEnabled={isDevLoginAllowed()}
            error="Too many failed attempts. Account is temporarily locked."
          />,
          { status: 429 },
        )
      }

      let cred = await passwordLookup(email)
      if (!cred || !cred.hash || !cred.user_id) {
        await dummyVerifyPassword(password)
        let reason = !cred || !cred.user_id ? 'user_not_found' : 'missing_password_hash'
        await recordAttempt(email, ip, 'failure', reason)
        return render(
          context,
          <LoginPage
            csrf={getCsrfToken(context)}
            entraEnabled={entraConfigured()}
            googleEnabled={googleConfigured()}
            devEnabled={isDevLoginAllowed()}
            error="Invalid email or password."
          />,
          { status: 401 },
        )
      }

      let valid = await verifyPassword(password, cred.hash)
      if (!valid) {
        await recordAttempt(email, ip, 'failure', 'bad_password')
        return render(
          context,
          <LoginPage
            csrf={getCsrfToken(context)}
            entraEnabled={entraConfigured()}
            googleEnabled={googleConfigured()}
            devEnabled={isDevLoginAllowed()}
            error="Invalid email or password."
          />,
          { status: 401 },
        )
      }

      if (cred.status !== 'active') {
        let reason = cred.status === 'suspended' ? 'account_disabled' : 'account_inactive'
        await recordAttempt(email, ip, 'failure', reason)
        return render(
          context,
          <LoginPage
            csrf={getCsrfToken(context)}
            entraEnabled={entraConfigured()}
            googleEnabled={googleConfigured()}
            devEnabled={isDevLoginAllowed()}
            error="Invalid email or password."
          />,
          { status: 401 },
        )
      }

      await recordAttempt(email, ip, 'success')
      let roles = await userRoles(cred.user_id)
      let activeRole = roles[0] || 'ext_user'
      let session = getSession(context)
      session.regenerateId(true)
      let authTime = new Date().toISOString()
      session.set('auth', {
        userId: cred.user_id,
        kind: 'external',
        email,
        activeRole,
        authMethod: 'pwd',
        authTime,
        stepUpAt: authTime,
        assignableRoles: roles.length > 0 ? roles : ['ext_user'],
        clientIp: ip,
        userAgent: ua,
      })
      return redirect(`${routes.mfa.challenge.href()}?returnTo=${encodeURIComponent(routes.session.profile.href())}`)
    },
    async logout(context) {
      let auth = getAuth(context)
      let isEntra = auth?.authMethod === 'entra' || (auth?.kind === 'internal' && entraConfigured())
      let session = getSession(context)
      session.destroy()
      if (isEntra && entraConfigured()) {
        let returnUrl = new URL(routes.session.login.href(), getAppBaseUrl()).toString()
        return redirect(entraLogoutUrl(returnUrl))
      }
      return redirect(routes.session.login.href())
    },
    chooseRole(context) {
      let auth = requireAuth(context)
      let roles = auth.assignableRoles ?? [auth.activeRole]
      if (roles.length <= 1) return redirect(routes.session.profile.href())
      return render(
        context,
        <ChooseRolePage csrf={getCsrfToken(context)} roles={roles} current={auth.activeRole} />,
      )
    },
    noAccess(context) {
      return render(context, <NoAccessPage />)
    },
    async sessionRole(context) {
      let auth = requireAuth(context)
      let form = (await context.get(FormData)) as FormData
      let role = ''
      try {
        role = requireText(form, 'role')
      } catch {
        return new Response('Role is required', { status: 400 })
      }
      if (!(auth.assignableRoles ?? []).includes(role)) {
        return forbiddenResponse(context, 'Role is not assigned to this user')
      }
      let session = getSession(context)
      try {
        await setSessionRole(session.id, role)
      } catch (err: any) {
        if (err?.code === '42501') {
          return forbiddenResponse(context, 'Role is not assigned to this user')
        }
        throw err
      }
      session.regenerateId(true)
      session.set('auth', { ...auth, activeRole: role })
      return redirect(routes.session.profile.href())
    },
    async profile(context) {
      let auth = requireAuth(context)
      let session = getSession(context)
      let identities: any[] = []
      let contact: any = null
      let flags: any[] = []
      if (auth.kind === 'external') {
        let client = getPgrst(context)
        let [idRows, contactRows, flagRows] = await Promise.all([
          userIdentities(session.id),
          client.rpc('my_contact', {}),
          client.select('flags', { order: 'fullname.asc' }),
        ])
        identities = idRows
        contact = contactRows?.[0] ?? null
        flags = flagRows ?? []
      }
      let sessions = await userSessions(session.id)
      let success = context.url.searchParams.get('success')
      let errorParam = context.url.searchParams.get('error')
      let msg =
        success === 'linked'
          ? 'Account linked successfully.'
          : success === 'unlinked'
          ? 'Account unlinked successfully.'
          : success === 'contact_updated'
          ? 'Contact information updated successfully.'
          : success === 'session_revoked'
          ? 'Session revoked successfully.'
          : success === 'all_sessions_revoked'
          ? 'All other sessions revoked successfully.'
          : undefined
      let errMsg =
        errorParam === 'sessions_revoke_failed'
          ? 'Failed to revoke other sessions.'
          : errorParam === 'contact_update_failed'
          ? 'Failed to update contact information.'
          : undefined
      return render(
        context,
        <ProfilePage
          userId={auth.userId}
          role={auth.activeRole}
          roles={auth.assignableRoles ?? [auth.activeRole]}
          csrf={getCsrfToken(context)}
          kind={auth.kind}
          identities={identities}
          sessions={sessions}
          contact={contact}
          flags={flags}
          message={msg}
          error={errMsg}
        />,
      )
    },
    async profileContact(context) {
      let auth = requireAuth(context)
      if (auth.kind !== 'external') {
        return forbiddenResponse(context, 'External account required')
      }
      let form = (await context.get(FormData)) as FormData
      let client = getPgrst(context)
      try {
        let displayName = optionalText(form, 'display_name', 100)
        let preferredLocale = optionalText(form, 'preferred_locale', 10) ?? 'en'
        let salutation = optionalText(form, 'salutation', 30)
        let mobilePhone = optionalText(form, 'mobile_phone', 40)
        let alternatePhone = optionalText(form, 'alternate_phone', 40)
        let timezone = optionalText(form, 'timezone', 64) ?? 'UTC'
        let line1 = optionalText(form, 'mailing_address_line_1', 200)
        let line2 = optionalText(form, 'mailing_address_line_2', 200)
        let city = optionalText(form, 'mailing_city', 120)
        let state = optionalText(form, 'mailing_state_province', 120)
        let postal = optionalText(form, 'mailing_postal_code', 40)
        let country = optionalText(form, 'mailing_country_code', 3)?.toUpperCase() ?? null

        await client.rpc('my_contact_update', {
          p_display_name: displayName,
          p_preferred_locale: preferredLocale,
          p_salutation: salutation,
          p_mobile_phone: mobilePhone,
          p_alternate_phone: alternatePhone,
          p_timezone: timezone,
          p_mailing_address_line_1: line1,
          p_mailing_address_line_2: line2,
          p_mailing_city: city,
          p_mailing_state_province: state,
          p_mailing_postal_code: postal,
          p_mailing_country_code: country,
        })
        if (isJsonOrProblemRequest(context.request)) {
          return Response.json({ ok: true }, { status: 200, headers: { 'Cache-Control': 'no-store' } })
        }
        return redirect(`${routes.session.profile.href()}?success=contact_updated`)
      } catch (error) {
        if (isJsonOrProblemRequest(context.request)) {
          return actionProblemResponse(context, error)
        }
        return redirect(`${routes.session.profile.href()}?error=contact_update_failed`)
      }
    },
    devMailbox(context) {
      if ((!devEnabled() && !isDevLoginAllowed()) || isProductionEnv()) {
        return new Response('Not Found', { status: 404 })
      }
      return new Response(JSON.stringify(devMailbox.getMessages()), {
        headers: { 'content-type': 'application/json', 'cache-control': 'no-store' },
      })
    },
    forgotPassword(context) {
      return render(
        context,
        <ForgotPasswordPage csrf={getCsrfToken(context)} />,
      )
    },
    async forgotPasswordSubmit(context) {
      let form = (await context.get(FormData)) as FormData
      let rawEmail = optionalText(form, 'email')?.toLowerCase() ?? ''
      let ip = clientIp(context)
      if (rawEmail) {
        try {
          let email = validateEmail(rawEmail, 'email')
          await requestPasswordReset(email, ip)
        } catch {
          // Ignore invalid email format to prevent account enumeration
        }
      }
      return render(
        context,
        <ForgotPasswordPage csrf={getCsrfToken(context)} submitted={true} />,
      )
    },
    resetPassword(context) {
      let token = context.params.token
      if (!token || !validateToken(token)) {
        return new Response('Invalid token', { status: 400 })
      }
      return render(
        context,
        <ResetPasswordPage token={token} csrf={getCsrfToken(context)} />,
      )
    },
    async resetPasswordSubmit(context) {
      let token = context.params.token
      if (!token || !validateToken(token)) {
        return new Response('Invalid token', { status: 400 })
      }
      let form = (await context.get(FormData)) as FormData
      let password = optionalText(form, 'password') ?? ''
      let confirmPassword = optionalText(form, 'confirmPassword') ?? ''

      if (password !== confirmPassword) {
        return render(
          context,
          <ResetPasswordPage token={token} csrf={getCsrfToken(context)} error="Passwords do not match." />,
          { status: 422 },
        )
      }

      let validation = validatePassword(password)
      if (!validation.valid) {
        return render(
          context,
          <ResetPasswordPage token={token} csrf={getCsrfToken(context)} error={validation.error} />,
          { status: 422 },
        )
      }

      let hash = await hashPassword(password)
      try {
        await setPassword(token, hash)
        let currentSession = getSession(context)
        if (currentSession) {
          currentSession.destroy()
        }
        return redirect(`${routes.session.login.href()}?reset=success`)
      } catch {
        return render(
          context,
          <ResetPasswordPage token={token} csrf={getCsrfToken(context)} error="Invalid or expired reset token." />,
          { status: 422 },
        )
      }
    },
    async profileSessionRevoke(context) {
      requireAuth(context)
      let form = (await context.get(FormData)) as FormData
      let sessionId: string | null = null
      try {
        sessionId = parseUuidOrNull(requireText(form, 'sessionId'))
      } catch {
        sessionId = null
      }
      let currentSession = getSession(context)
      if (!sessionId) {
        return new Response('Invalid session id', { status: 400 })
      }
      try {
        if (sessionId === currentSession.id) {
          currentSession.destroy()
          return redirect(routes.session.login.href())
        }
        await revokeSession(currentSession.id, sessionId)
        return redirect(`${routes.session.profile.href()}?success=session_revoked`)
      } catch {
        return redirect(routes.session.profile.href())
      }
    },
    async profileSessionRevokeAll(context) {
      requireAuth(context)
      let currentSession = getSession(context)
      try {
        await revokeAllSessions(currentSession.id, true)
        return redirect(`${routes.session.profile.href()}?success=all_sessions_revoked`)
      } catch {
        return redirect(`${routes.session.profile.href()}?error=sessions_revoke_failed`)
      }
    },
  },
})
