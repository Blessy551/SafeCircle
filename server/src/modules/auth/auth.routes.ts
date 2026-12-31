import { Router } from 'express';
import { type AuthRequest, requireAuth } from './auth.middleware.js';
import { deleteAccount } from './accountDeletion.service.js';
import {
  deleteAccountSchema,
  forgotPasswordSchema,
  loginSchema,
  refreshSchema,
  registerSchema,
  resetPasswordSchema,
  signOutSchema,
  forgotPinSchema,
  resetPinSchema,
  updateMeSchema,
  verifyEmailSchema,
  verifyPinSchema,
} from './auth.schema.js';
import * as authService from './auth.service.js';
import { forgotPin, resetPin } from './pinReset.service.js';
import { signOut } from './signOut.service.js';

export const authRouter = Router();
export const meRouter = Router();

authRouter.post('/register', async (req, res, next) => {
  try {
    const data = registerSchema.parse(req.body);
    const result = await authService.register(data);
    res.status(201).json(result);
  } catch (err) {
    next(err);
  }
});

authRouter.post('/verify-email', async (req, res, next) => {
  try {
    const data = verifyEmailSchema.parse(req.body);
    res.json(await authService.verifyEmail(data));
  } catch (err) {
    next(err);
  }
});

authRouter.post('/resend-code', async (req, res, next) => {
  try {
    const data = loginSchema.parse(req.body);
    const result = await authService.resendCode(data);
    if (result.devCode) res.json(result);
    else res.status(204).send();
  } catch (err) {
    next(err);
  }
});

/** Answers the same whether or not the address has an account. */
authRouter.post('/forgot-password', async (req, res, next) => {
  try {
    const { email } = forgotPasswordSchema.parse(req.body);
    const result = await authService.forgotPassword(email);
    if (result.devCode) res.json(result);
    else res.status(204).send();
  } catch (err) {
    next(err);
  }
});

authRouter.post('/reset-password', async (req, res, next) => {
  try {
    const data = resetPasswordSchema.parse(req.body);
    res.json(await authService.resetPassword(data));
  } catch (err) {
    next(err);
  }
});

authRouter.post('/login', async (req, res, next) => {
  try {
    const data = loginSchema.parse(req.body);
    const result = await authService.login(data);
    res.json(result);
  } catch (err) {
    next(err);
  }
});

authRouter.post('/refresh', async (req, res, next) => {
  try {
    const { refreshToken } = refreshSchema.parse(req.body);
    const result = await authService.refreshTokens(refreshToken);
    res.json(result);
  } catch (err) {
    next(err);
  }
});

authRouter.post('/verify-pin', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    const { pin } = verifyPinSchema.parse(req.body);
    res.json(await authService.verifyPin(req.userId!, pin));
  } catch (err) {
    next(err);
  }
});

authRouter.post('/logout', async (req, res, next) => {
  try {
    const { refreshToken } = refreshSchema.parse(req.body);
    await authService.logout(refreshToken);
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});

meRouter.get('/', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    const user = await authService.getMe(req.userId!);
    res.json({ user });
  } catch (err) {
    next(err);
  }
});

/** Deletes the account and everything tied to it. The duress PIN answers the same and deletes nothing. */
meRouter.delete('/', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    const data = deleteAccountSchema.parse(req.body ?? {});
    await deleteAccount(req.userId!, data);
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});

meRouter.post('/sign-out', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    await signOut(req.userId!, signOutSchema.parse(req.body));
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});

/** The safe PIN is forgotten: the password first, then a code by email. Not while a trip is open. */
meRouter.post('/pin/forgot', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    const { password } = forgotPinSchema.parse(req.body);
    const result = await forgotPin(req.userId!, password);
    if (result.devCode) res.json(result);
    else res.status(204).send();
  } catch (err) {
    next(err);
  }
});

meRouter.post('/pin/reset', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    await resetPin(req.userId!, resetPinSchema.parse(req.body));
    res.json({ user: await authService.getMe(req.userId!) });
  } catch (err) {
    next(err);
  }
});

meRouter.put('/', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    const data = updateMeSchema.parse(req.body);
    const user = await authService.updateMe(req.userId!, data);
    res.json({ user });
  } catch (err) {
    next(err);
  }
});
