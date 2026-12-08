import { isDevMode } from '@angular/core';
import { LogLevel, OpenIdConfiguration } from 'angular-auth-oidc-client';

/** Endereço da loja que o navegador está usando; só o que o login precisa saber dele. */
export type PageLocation = Pick<Location, 'hostname' | 'host' | 'protocol' | 'origin'>;

const LOCAL_HOSTNAMES = new Set(['localhost', '127.0.0.1']);

/**
 * Onde o login acontece. É o único lugar com endereços do Keycloak e da loja
 * (ADR 39):
 *
 * - em `localhost` (o `make up`), o Keycloak fica em `localhost:8180` e a loja em
 *   `localhost:4200`, os endereços do cliente `lotou-web` no realm;
 * - em qualquer outro endereço (a demo pública), o Keycloak fica no subdomínio
 *   `auth.` da loja, atrás do mesmo proxy HTTPS. Assim a mesma imagem serve em
 *   qualquer domínio, sem configuração no momento do build.
 */
export function authSettingsFor(page: PageLocation) {
  const local = LOCAL_HOSTNAMES.has(page.hostname);
  return {
    /** Realm do Keycloak; o mesmo emissor que o gateway confere no token. */
    authority: local
      ? 'http://localhost:8180/realms/lotou'
      : `${page.protocol}//auth.${page.host}/realms/lotou`,
    /** Cliente público: sem segredo no navegador, autenticado com PKCE. */
    clientId: 'lotou-web',
    /** Para onde o Keycloak devolve o comprador depois do login e do logout. */
    redirectUrl: local ? 'http://localhost:4200/' : `${page.origin}/`,
    // Sem `email`: a loja não precisa do e-mail, e um dado pessoal a menos circula no navegador.
    scope: 'openid profile',
  };
}

export const AUTH_SETTINGS = authSettingsFor(globalThis.location);

/**
 * Authorization Code com PKCE, com renovação do token por refresh token (sem
 * iframe). O access token dura 5 minutos no realm; a biblioteca o renova 30 s
 * antes de vencer.
 */
export const OIDC_CONFIG: OpenIdConfiguration = {
  authority: AUTH_SETTINGS.authority,
  clientId: AUTH_SETTINGS.clientId,
  redirectUrl: AUTH_SETTINGS.redirectUrl,
  postLogoutRedirectUri: AUTH_SETTINGS.redirectUrl,
  scope: AUTH_SETTINGS.scope,
  responseType: 'code',
  silentRenew: true,
  useRefreshToken: true,
  renewTimeBeforeTokenExpiresInSeconds: 30,
  // O Keycloak entrega refresh token no fluxo padrão, sem pedir `offline_access`.
  disableRefreshTokenOfflineAccessScopeWarning: true,
  // O nome vem do ID token; não precisa chamar o userinfo.
  autoUserInfo: false,
  // A volta do login é tratada pelo AuthService, que leva o comprador à página que ele queria.
  triggerAuthorizationResultEvent: true,
  // Os logs de depuração da biblioteca mostram tokens: nunca em produção.
  logLevel: isDevMode() ? LogLevel.Warn : LogLevel.None,
};
