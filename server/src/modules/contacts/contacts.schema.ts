import { z } from 'zod';

export const searchAccountsSchema = z.object({
  name: z.string().trim().min(3, 'Type at least 3 letters.').max(100),
});
