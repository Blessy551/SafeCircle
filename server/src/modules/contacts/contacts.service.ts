import mongoose from 'mongoose';
import { eventBus } from '../../agents/eventBus.js';
import { AppError } from '../../lib/errors.js';
import { verifyPin } from '../auth/auth.service.js';
import { CircleModel } from '../circles/circles.model.js';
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

export async function listContacts(userId: string, circleId: string): Promise<IContact[]> {
  await assertCircleOwner(userId, circleId);
  return ContactModel.find({ circleId }).sort({ createdAt: 1 });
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
  return ContactModel.create({ circleId, ...input });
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

  Object.assign(contact, input);
  await contact.save();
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
  eventBus.emit('contact.removed', { ownerId: userId, contactId, contactName: contact.name });
}
