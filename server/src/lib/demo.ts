/** Email domain of the built-in demo accounts. It cannot receive mail. */
export const DEMO_DOMAIN = 'demo.safecircle.local';

export function isDemoEmail(email: string): boolean {
  return email.toLowerCase().endsWith(`@${DEMO_DOMAIN}`);
}
