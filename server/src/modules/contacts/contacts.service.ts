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

export async function createContact(
  userId: string,
  circleId: string,
  input: {
    name: string;
    relationship: string;
    email: string;
    phone: string;
    role: ContactRole;
  },
): Promise<IContact> {
  await assertCircleOwner(userId, circleId);
  const contact = await ContactModel.create({ circleId, ...input });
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
