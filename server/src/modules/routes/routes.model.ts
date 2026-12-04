import mongoose, { type Document, Schema, type Types } from 'mongoose';

export interface IRouteProfile extends Document {
  userId: Types.ObjectId;
  originCell: string;
  destCell: string;
  cells: Record<string, number>;
  hourBuckets: Record<string, number>;
  tripCount: number;
  updatedAt: Date;
}

const routeProfileSchema = new Schema<IRouteProfile>(
  {
    userId: { type: Schema.Types.ObjectId, ref: 'User', required: true },
    originCell: { type: String, required: true },
    destCell: { type: String, required: true },
    cells: { type: Schema.Types.Mixed, default: {} },
    hourBuckets: { type: Schema.Types.Mixed, default: {} },
    tripCount: { type: Number, default: 0 },
  },
  { timestamps: true },
);

routeProfileSchema.index({ userId: 1, originCell: 1, destCell: 1 }, { unique: true });

export const RouteProfileModel = mongoose.model<IRouteProfile>(
  'RouteProfile',
  routeProfileSchema,
);
