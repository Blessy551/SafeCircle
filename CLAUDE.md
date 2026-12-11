# SafeCircle: rules for the coding agent

Read these before any task: `01-requirements-and-system-design.md`, then the spec for the part you are building (`02-backend-spec.md` or `03-ui-spec.md`).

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

# Engineering Standards

- Understand the existing architecture before modifying code.
- Never implement features without understanding their dependencies.
- Prefer simple, maintainable solutions over clever abstractions.
- Follow separation of concerns and SOLID principles where appropriate.
- Keep components small and responsibilities clearly defined.
- Avoid duplicate logic and unnecessary dependencies.
- Use strict typing. Avoid unnecessary `any`.
- Handle loading, error, empty and success states.
- Validate all external inputs.
- Never silently swallow errors.
- Preserve existing functionality when refactoring.
- Do not rewrite working code unnecessarily.

# Design Standards

- Avoid generic AI-generated UI patterns.
- Establish a consistent design system.
- Use intentional typography, spacing and visual hierarchy.
- Prioritise accessibility and responsiveness.
- Every interactive element must work.
- Avoid unnecessary animations and visual clutter.
- Use polished loading states, transitions and micro-interactions.

# Before Completing Any Task

1. Run relevant tests.
2. Check for lint and type errors.
3. Review the changed files.
4. Remove unnecessary code.
5. Explain what changed and any remaining issues.


Context: SafeCircle is a personal-safety website. Stack: Node/Express/TypeScript/MongoDB/Socket.IO server (server/), Flutter web app for the traveller (mobile/), React/Vite "circle view" for watchers (web/), deployed with infra/deploy.ps1 (Docker Compose + Caddy on EC2). Live at https://safecircle-app.duckdns.org.

Rules for this task:
- First read the relevant code and tell me what you found before changing anything. If what I describe doesn't match the code, stop and tell me.
- Create a new branch off the latest main for this task. Don't commit to main.
- Change only what this task needs. Don't refactor unrelated code, don't add dependencies unless you say why first.
- Don't remove or weaken existing safety behaviour (SOS, escalation, PIN checks, duress PIN) without asking.
- Add or update server tests for any server logic you change. Run the server tests and `flutter analyze` in mobile/ before finishing. Run `npm run build` in web/ if you touched it.
- If a change needs a new .env variable, add it to the .env template in infra/ and list it in your summary.
- Finish with: files changed, what to test manually, any migration or deploy-order notes, and anything you weren't sure about.