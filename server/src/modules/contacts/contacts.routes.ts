import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { contactsDirectory } from '../circles/circles.service.js';
import { searchAccountsSchema } from './contacts.schema.js';
import * as contactsService from './contacts.service.js';

export const contactsRouter = Router();

contactsRouter.use(requireAuth);

/** Everyone who shares at least one circle with you. */
contactsRouter.get('/', async (req: AuthRequest, res, next) => {
  try {
    res.json({ contacts: await contactsDirectory(req.userId!) });
  } catch (err) {
    next(err);
  }
});

contactsRouter.get('/search', async (req: AuthRequest, res, next) => {
  try {
    const { name } = searchAccountsSchema.parse(req.query);
    res.json({ accounts: await contactsService.searchAccounts(req.userId!, name) });
  } catch (err) {
    next(err);
  }
});
