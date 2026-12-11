import { UserModel } from '../auth/auth.model.js';

function maskEmail(email: string): string {
  const [local = '', domain = ''] = email.split('@');
  return `${local.slice(0, 1)}***@${domain}`;
}

function escapeRegex(s: string): string {
  return s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

/**
 * Finds verified accounts by exact full name (case-insensitive). The email is masked so the result
 * only helps tell two people with the same name apart; the real address stays server-side.
 */
export async function searchAccounts(userId: string, name: string) {
  const users = await UserModel.find({
    _id: { $ne: userId },
    emailVerified: true,
    name: { $regex: `^${escapeRegex(name)}$`, $options: 'i' },
  })
    .select('name email')
    .limit(10);
  return users.map((u) => ({ userId: String(u._id), name: u.name, maskedEmail: maskEmail(u.email) }));
}
