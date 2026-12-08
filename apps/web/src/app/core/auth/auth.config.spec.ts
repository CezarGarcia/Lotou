import { authSettingsFor, type PageLocation } from './auth.config';

function page(url: string): PageLocation {
  const { hostname, host, protocol, origin } = new URL(url);
  return { hostname, host, protocol, origin };
}

describe('authSettingsFor', () => {
  it('usa o Keycloak local quando a loja abre em localhost', () => {
    const settings = authSettingsFor(page('http://localhost:4200/shows/1'));

    expect(settings.authority).toBe('http://localhost:8180/realms/lotou');
    expect(settings.redirectUrl).toBe('http://localhost:4200/');
  });

  it('usa o Keycloak local também em 127.0.0.1', () => {
    expect(authSettingsFor(page('http://127.0.0.1:4200/')).authority).toBe(
      'http://localhost:8180/realms/lotou',
    );
  });

  it('procura o Keycloak no subdomínio auth. quando a loja está num domínio público', () => {
    const settings = authSettingsFor(page('https://lotou.duckdns.org/'));

    expect(settings.authority).toBe('https://auth.lotou.duckdns.org/realms/lotou');
    expect(settings.redirectUrl).toBe('https://lotou.duckdns.org/');
  });
});
