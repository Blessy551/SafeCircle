import { UserModel } from '../auth/auth.model.js';

function maskEmail(email: string): string {
  const [local = '', domain = ''] = email.split('@');
  return `${local.slice(0, 1)}***@${domain}`;
}

function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

/** At most this many typed words count, so a pasted paragraph cannot build a huge pattern. */
const MAX_WORDS = 5;

/**
 * Every typed word must be a whole word of the name, in any order, ignoring case and extra
 * spaces: "ravi" and "kumar ravi" find "Ravi Kumar", "rav" does not. Whole words, not
 * prefixes, so three letters cannot sweep the directory.
 */
function wholeWordsPattern(query: string): string {
  const words = query.trim().split(/\s+/).filter(Boolean).slice(0, MAX_WORDS);
  return `^${words.map((w) => `(?=.*(?:^|\\s)${escapeRegex(w)}(?:\\s|$))`).join('')}`;
}

/**
 * Finds verified accounts by name. The email is masked so the result only helps tell two people
 * with the same name apart; the real address stays server-side. You are never in your own
 * results; `matchesYou` says the name was yours, so the app can say so instead of "no account".
 */
export async function searchAccounts(userId: string, name: string) {
  const pattern = wholeWordsPattern(name);
  const [users, you] = await Promise.all([
    UserModel.find({
      _id: { $ne: userId },
      emailVerified: true,
      name: { $regex: pattern, $options: 'i' },
    })
      .select('name email')
      .limit(10),
    UserModel.exists({ _id: userId, name: { $regex: pattern, $options: 'i' } }),
  ]);
  return {
    accounts: users.map((u) => ({ userId: String(u._id), name: u.name, maskedEmail: maskEmail(u.email) })),
    matchesYou: Boolean(you),
  };
}
