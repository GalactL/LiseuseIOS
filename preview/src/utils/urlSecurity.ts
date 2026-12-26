/**
 * Mirrors `URLSecurityValidator.swift` and `WebSourceError.swift` in French.
 * Strictly enforces HTTPS and blocks localhost / private / link-local hosts.
 */

export interface UrlValidationResult {
  ok: boolean;
  url?: URL;
  host?: string;
  error?: string;
}

export function isLocalOrPrivateHost(rawHost: string): boolean {
  const host = rawHost.trim().toLowerCase().replace(/^\[|\]$/g, '');
  if (!host) return true;
  if (
    host === 'localhost' ||
    host.endsWith('.localhost') ||
    host.endsWith('.local') ||
    host.endsWith('.internal') ||
    host === '::1' ||
    host === '0.0.0.0'
  ) {
    return true;
  }

  // IPv4 private / loopback / link-local ranges
  const ipv4Match = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(host);
  if (ipv4Match) {
    const a = Number(ipv4Match[1]);
    const b = Number(ipv4Match[2]);
    if (a === 127) return true; // 127.0.0.0/8
    if (a === 10) return true; // 10.0.0.0/8
    if (a === 172 && b >= 16 && b <= 31) return true; // 172.16.0.0/12
    if (a === 192 && b === 168) return true; // 192.168.0.0/16
    if (a === 169 && b === 254) return true; // link-local
    if (a === 0) return true;
  }

  // IPv6 private / link-local
  if (host.startsWith('fc') || host.startsWith('fd') || host.startsWith('fe80:')) {
    return true;
  }

  return false;
}

export function validateHttpsUrl(rawInput: string): UrlValidationResult {
  const trimmed = rawInput.trim();
  if (!trimmed) {
    return { ok: false, error: 'Veuillez saisir une adresse HTTPS valide.' };
  }

  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return {
      ok: false,
      error: "L'adresse saisie est invalide. Utilisez une URL complète commençant par https://.",
    };
  }

  if (parsed.protocol !== 'https:') {
    return {
      ok: false,
      error:
        'Seuls les liens chiffrés HTTPS sont autorisés. Les adresses HTTP non sécurisées sont bloquées automatiquement.',
    };
  }

  const host = parsed.hostname.toLowerCase();
  if (!host || !host.includes('.') || isLocalOrPrivateHost(host)) {
    return {
      ok: false,
      error:
        'Les adresses locales ou privées (localhost, réseau interne) sont bloquées pour votre sécurité.',
    };
  }

  return { ok: true, url: parsed, host };
}

export function parseAllowedHostsInput(raw: string): string[] {
  return Array.from(
    new Set(
      raw
        .split(/[\s,;]+/)
        .map((h) => h.trim().toLowerCase().replace(/^https?:\/\//, '').replace(/\/.*$/, ''))
        .filter(Boolean)
    )
  );
}

export function isHostAllowed(host: string, allowedHosts: readonly string[]): boolean {
  const normalized = host.trim().toLowerCase();
  return allowedHosts.some((allowed) => {
    const clean = allowed.trim().toLowerCase();
    return normalized === clean || normalized.endsWith(`.${clean}`);
  });
}
