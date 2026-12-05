# SafeCircle: rules for the coding agent

Read these before any task: `docs/01-requirements-and-system-design.md`, then the spec for the part you are building (`docs/02-backend-spec.md` or `docs/03-ui-spec.md`).

Rules
- Do the task in the prompt only. Do not add features, refactor unrelated code, or rewrite the docs.
- Do not build any admin, warden, hostel or college role. It was removed on purpose.
- No emoji anywhere in code strings, UI, emails or SMS.
- Backend: TypeScript, Express, Mongoose, zod. Routes thin, logic in services, agents talk only through the event bus.
- Every alert goes through the `AlertProvider` interface. Default provider is `console`. Never call AWS directly from a service.
- SOS, location points and check-ins are idempotent by client-generated ids.
- Use the exact palette and copy from the UI spec. Never use red except for SOS.
- Keep output small: no long explanations, no extra README, no example data files unless asked.
- After each task: run the tests or the app, fix what fails, then give a 5-line summary of what changed and how to run it.
Never build admin, warden or hostel features