import mongoose, { type Document, Schema, type Types } from 'mongoose';

export interface ICircle extends Document {
  ownerId: Types.ObjectId;
  name: string;
  createdAt: Date;
  updatedAt: Date;
}

const circleSchema = new Schema<ICircle>(
  {
    ownerId: { type: Schema.Types.ObjectId, ref: 'User', required: true, index: true },
    name: { type: String, required: true, trim: true },
  },
  { timestamps: true },
);

export const CircleModel = mongoose.model<ICircle>('Circle', circleSchema);
