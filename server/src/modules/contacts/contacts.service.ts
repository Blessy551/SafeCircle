import mongoose from 'mongoose';
import { AppError } from '../../lib/errors.js';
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

export async function deleteContact(userId: string, contactId: string): Promise<void> {
  assertObjectId(contactId, 'contact');
  const contact = await ContactModel.findById(contactId);
  if (!contact) {
    throw new AppError(404, 'CONTACT_NOT_FOUND', 'Contact not found.');
  }
  await assertCircleOwner(userId, String(contact.circleId));
  await contact.deleteOne();
}
