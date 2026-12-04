import mongoose from 'mongoose';
import { AppError } from '../../lib/errors.js';
import { ContactModel } from '../contacts/contacts.model.js';
import { CircleModel, type ICircle } from './circles.model.js';

function assertObjectId(id: string, label = 'circle'): void {
  if (!mongoose.Types.ObjectId.isValid(id)) {
    throw new AppError(400, 'INVALID_ID', `Invalid ${label} id.`);
  }
}

export async function listCircles(userId: string): Promise<ICircle[]> {
  return CircleModel.find({ ownerId: userId }).sort({ createdAt: 1 });
}

export async function createCircle(userId: string, name: string): Promise<ICircle> {
  return CircleModel.create({ ownerId: userId, name });
}

export async function updateCircle(
  userId: string,
  circleId: string,
  name: string,
): Promise<ICircle> {
  assertObjectId(circleId);
  const circle = await CircleModel.findOneAndUpdate(
    { _id: circleId, ownerId: userId },
    { $set: { name } },
    { new: true },
  );
  if (!circle) {
    throw new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');
  }
  return circle;
}

export async function deleteCircle(userId: string, circleId: string): Promise<void> {
  assertObjectId(circleId);
  const circle = await CircleModel.findOneAndDelete({ _id: circleId, ownerId: userId });
  if (!circle) {
    throw new AppError(404, 'CIRCLE_NOT_FOUND', 'Circle not found.');
  }
  await ContactModel.deleteMany({ circleId: circle._id });
}
