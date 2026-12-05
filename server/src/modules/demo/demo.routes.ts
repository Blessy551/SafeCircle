import { Router } from 'express';
import { z } from 'zod';
import { type AuthRequest, requireAuth } from '../auth/auth.middleware.js';
import * as demoService from './demo.service.js';

export const demoRouter = Router();

const loginSchema = z.object({ persona: z.enum(['student', 'parent', 'brother', 'friend']) });

demoRouter.get('/personas', (_req, res) => {
  res.json({ personas: demoService.PERSONAS });
});

demoRouter.get('/scenarios', (_req, res) => {
  res.json({ scenarios: demoService.SCENARIOS });
});

demoRouter.post('/login', async (req, res, next) => {
  try {
    const { persona } = loginSchema.parse(req.body);
    res.json(await demoService.demoLogin(persona));
  } catch (err) {
    next(err);
  }
});

demoRouter.post('/scenarios/:id', requireAuth, async (req: AuthRequest, res, next) => {
  try {
    res.json(await demoService.runScenario(req.userId!, String(req.params.id)));
  } catch (err) {
    next(err);
  }
});
