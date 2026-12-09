import { Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { createContactSchema, deleteContactSchema, searchAccountsSchema, updateContactSchema } from './contacts.schema.js';
import * as contactsService from './contacts.service.js';

export const circleContactsRouter = Router({ mergeParams: true });
export const contactsRouter = Router();

circleContactsRouter.use(requireAuth);
contactsRouter.use(requireAuth);

circleContactsRouter.get('/', async (req: AuthRequest, res, next) => {
  try {
    const contacts = await contactsService.listContacts(req.userId!, String(req.params.id));
    res.json({ contacts });
  } catch (err) {
    next(err);
  }
});

circleContactsRouter.post('/', async (req: AuthRequest, res, next) => {
  try {
    const data = createContactSchema.parse(req.body);
    const contact = await contactsService.createContact(req.userId!, String(req.params.id), data);
    res.status(201).json({ contact });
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

contactsRouter.put('/:id', async (req: AuthRequest, res, next) => {
  try {
    const data = updateContactSchema.parse(req.body);
    const contact = await contactsService.updateContact(req.userId!, String(req.params.id), data);
    res.json({ contact });
  } catch (err) {
    next(err);
  }
});

contactsRouter.delete('/:id', async (req: AuthRequest, res, next) => {
  try {
    const { pin } = deleteContactSchema.parse(req.body ?? {});
    await contactsService.deleteContact(req.userId!, String(req.params.id), pin);
    res.status(204).send();
  } catch (err) {
    next(err);
  }
});
