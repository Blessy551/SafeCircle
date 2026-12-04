import mongoose, { type Document, Schema } from 'mongoose';

export type PlaceType = 'police' | 'hospital' | 'shop';

export interface CachedPlaceItem {
  id: string;
  name: string;
  type: PlaceType;
  lat: number;
  lng: number;
  openingHours: string | null;
  hoursListed: boolean;
}

export interface IPlacesCache extends Document {
  geohashKey: string;
  type: PlaceType;
  results: CachedPlaceItem[];
  fetchedAt: Date;
}

const placesCacheSchema = new Schema<IPlacesCache>({
  geohashKey: { type: String, required: true },
  type: { type: String, enum: ['police', 'hospital', 'shop'], required: true },
  results: { type: Schema.Types.Mixed, default: [] },
  fetchedAt: { type: Date, default: () => new Date(), required: true },
});

placesCacheSchema.index({ geohashKey: 1, type: 1 }, { unique: true });
placesCacheSchema.index({ fetchedAt: 1 }, { expireAfterSeconds: 7 * 24 * 60 * 60 });

export const PlacesCacheModel = mongoose.model<IPlacesCache>('PlacesCache', placesCacheSchema);
