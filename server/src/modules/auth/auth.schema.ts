import { z } from 'zod';

export const registerSchema = z.object({
  name: z.string().trim().min(1, 'Name is required').max(100),
  email: z.string().trim().email('Valid email is required'),
  phone: z.string().trim().min(6, 'Valid phone number is required').max(20),
  password: z.string().min(8, 'Password must be at least 8 characters').max(128),
});

export const loginSchema = z.object({
  email: z.string().trim().email('Valid email is required'),
  password: z.string().min(1, 'Password is required'),
});

export const refreshSchema = z.object({
  refreshToken: z.string().min(1, 'Refresh token is required'),
});

export const updateMeSchema = z.object({
  name: z.string().trim().min(1).max(100).optional(),
  phone: z.string().trim().min(6).max(20).optional(),
  shakeEnabled: z.boolean().optional(),
  duressPin: z
    .string()
    .regex(/^\d{4,6}$/, 'Duress PIN must be 4 to 6 digits')
    .nullable()
    .optional(),
  safePin: z
    .string()
    .regex(/^\d{4,6}$/, 'PIN must be 4 to 6 digits')
    .optional(),
  currentPin: z
    .string()
    .regex(/^\d{4,6}$/, 'PIN must be 4 to 6 digits')
    .optional(),
});

export const verifyPinSchema = z.object({
  pin: z.string().regex(/^\d{4,6}$/, 'PIN must be 4 to 6 digits'),
});
