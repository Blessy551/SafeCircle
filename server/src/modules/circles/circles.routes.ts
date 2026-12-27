import { type NextFunction, type Response, Router } from 'express';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import { createCircleSchema, inviteSchema, joinCircleSchema, pinBodySchema, updateCircleSchema } from './circles.schema.js';
import * as circles from './circles.service.js';

export const circlesRouter = Router();

circlesRouter.use(requireAuth);

type Handler = (req: AuthRequest, res: Response) => Promise<void>;
const route = (fn: Handler) => (req: AuthRequest, res: Response, next: NextFunction) => fn(req, res).catch(next);
const id = (req: AuthRequest, key = 'id') => String(req.params[key]);

circlesRouter.get('/', route(async (req, res) => {
  res.json({ circles: await circles.listCircles(req.userId!) });
}));

// Fixed paths first so they are not read as a circle id.
circlesRouter.post('/join', route(async (req, res) => {
  const { code } = joinCircleSchema.parse(req.body);
  res.json({ circle: await circles.joinByCode(req.userId!, code) });
}));

circlesRouter.get('/invites', route(async (req, res) => {
  res.json({ invites: await circles.listInvites(req.userId!) });
}));

circlesRouter.post('/invites/:id/accept', route(async (req, res) => {
  res.json({ circle: await circles.acceptInvite(req.userId!, id(req)) });
}));

circlesRouter.post('/invites/:id/decline', route(async (req, res) => {
  await circles.declineInvite(req.userId!, id(req));
  res.status(204).send();
}));

circlesRouter.post('/', route(async (req, res) => {
  const { name } = createCircleSchema.parse(req.body);
  res.status(201).json({ circle: await circles.createCircle(req.userId!, name) });
}));

circlesRouter.patch('/:id', route(async (req, res) => {
  const { name } = updateCircleSchema.parse(req.body);
  res.json({ circle: await circles.renameCircle(req.userId!, id(req), name) });
}));

circlesRouter.delete('/:id', route(async (req, res) => {
  const { pin } = pinBodySchema.parse(req.body ?? {});
  await circles.deleteCircle(req.userId!, id(req), pin);
  res.status(204).send();
}));

circlesRouter.post('/:id/code/rotate', route(async (req, res) => {
  res.json(await circles.rotateCode(req.userId!, id(req)));
}));

circlesRouter.post('/:id/invites', route(async (req, res) => {
  const { userId } = inviteSchema.parse(req.body);
  await circles.inviteUser(req.userId!, id(req), userId);
  res.status(201).json({ invited: true });
}));

circlesRouter.delete('/:id/members/:userId', route(async (req, res) => {
  const { pin } = pinBodySchema.parse(req.body ?? {});
  await circles.removeMember(req.userId!, id(req), id(req, 'userId'), pin);
  res.status(204).send();
}));

circlesRouter.post('/:id/leave', route(async (req, res) => {
  const { pin } = pinBodySchema.partial().parse(req.body ?? {});
  await circles.leaveCircle(req.userId!, id(req), pin);
  res.status(204).send();
}));

circlesRouter.delete('/:id/email-only/:entryId', route(async (req, res) => {
  const { pin } = pinBodySchema.parse(req.body ?? {});
  await circles.deleteEmailOnly(req.userId!, id(req), id(req, 'entryId'), pin);
  res.status(204).send();
}));
