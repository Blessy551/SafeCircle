import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { verifyPin } from '../auth/auth.service.js';
import { UserModel } from '../auth/auth.model.js';
import { CircleModel } from '../circles/circles.model.js';
import { inviteContactIfUser, removeMemberByEmail } from '../circles/circles.service.js';
import { ContactModel, type ContactRole, type IContact } from './contacts.model.js';

function assertObjectId(id: string, label: string): void {
  if (!mongoose.Types.ObjectId.isValid(id)) {
    throw new AppError(400, 'INVALID_ID', `Invalid ${label} id.`);
  }
}

async function assertCircleOwner(userId: string, circleId: string): Promise<void> {
  assertObjectId(circleId, 'circle');
  const circle = await CircleModel.findOne({ _id: circleId, ownerId: userId });
  if (!circle) {
    throw new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');
  }
}

export async function listContacts(
  userId: string,
  circleId: string,
): Promise<Array<ReturnType<IContact['toJSON']> & { joined: boolean }>> {
  await assertCircleOwner(userId, circleId);
  const [contacts, circle] = await Promise.all([
    ContactModel.find({ circleId }).sort({ createdAt: 1 }),
    CircleModel.findById(circleId).select('memberIds'),
  ]);
  // `joined`: this person has an account and accepted the invite, so the circle is mutual.
  const members = await UserModel.find({ _id: { $in: circle?.memberIds ?? [] } }).select('email');
  const joinedEmails = new Set(members.map((m) => m.email));
  return contacts.map((c) => ({ ...c.toJSON(), joined: joinedEmails.has(c.email) }));
}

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

export async function createContact(
  userId: string,
  circleId: string,
  input: {
    userId?: string;
    name?: string;
    relationship: string;
    email?: string;
    phone?: string;
    role: ContactRole;
  },
): Promise<IContact> {
  await assertCircleOwner(userId, circleId);
  let details: { name: string; email: string; phone: string };
  if (input.userId) {
    if (input.userId === userId) throw new AppError(400, 'SELF_CONTACT', 'You cannot add yourself.');
    const account = await UserModel.findById(input.userId).select('name email phone');
    if (!account) throw new AppError(404, 'ACCOUNT_NOT_FOUND', 'That account no longer exists.');
    if (await ContactModel.exists({ circleId, email: account.email })) {
      throw new AppError(409, 'ALREADY_IN_CIRCLE', `${account.name} is already in this circle.`);
    }
    details = { name: account.name, email: account.email, phone: account.phone };
  } else {
    details = { name: input.name!, email: input.email!, phone: input.phone! };
  }
  const contact = await ContactModel.create({
    circleId,
    ...details,
    relationship: input.relationship,
    role: input.role,
  });
  const circle = await CircleModel.findById(circleId);
  if (circle) await inviteContactIfUser(circle, contact.email);
  return contact;
}

export async function updateContact(
  userId: string,
  contactId: string,
  input: Partial<{
    name: string;
    relationship: string;
    email: string;
    phone: string;
    role: ContactRole;
  }>,
): Promise<IContact> {
  assertObjectId(contactId, 'contact');
  const contact = await ContactModel.findById(contactId);
  if (!contact) {
    throw new AppError(404, 'CONTACT_NOT_FOUND', 'Contact not found.');
  }
  await assertCircleOwner(userId, String(contact.circleId));

  const previousEmail = contact.email;
  Object.assign(contact, input);
  await contact.save();
  if (contact.email !== previousEmail) {
    // A new address is a new person: the old one leaves the circle, the new one is invited.
    await removeMemberByEmail(String(contact.circleId), previousEmail);
    const circle = await CircleModel.findById(contact.circleId);
    if (circle) await inviteContactIfUser(circle, contact.email);
  }
  return contact;
}

/**
 * Removes a contact after checking the safe PIN. The duress PIN looks like success to
 * whoever is watching the screen but changes nothing, so a coerced user keeps their circle.
 */
export async function deleteContact(userId: string, contactId: string, pin: string): Promise<void> {
  assertObjectId(contactId, 'contact');
  const contact = await ContactModel.findById(contactId);
  if (!contact) {
    throw new AppError(404, 'CONTACT_NOT_FOUND', 'Contact not found.');
  }
  await assertCircleOwner(userId, String(contact.circleId));

  const result = await verifyPin(userId, pin);
  if (!result.ok) {
    if ('lockedUntilMs' in result) {
      throw new AppError(429, 'PIN_LOCKED', 'Too many wrong PIN attempts. Try again later.');
    }
    const left = result.attemptsLeft;
    throw new AppError(403, 'INVALID_PIN', `Wrong PIN. ${left} ${left === 1 ? 'attempt' : 'attempts'} left.`);
  }
  if (result.mode === 'duress') return;

  await contact.deleteOne();
  await removeMemberByEmail(String(contact.circleId), contact.email);
  eventBus.emit('contact.removed', { ownerId: userId, contactId, contactName: contact.name });
}
