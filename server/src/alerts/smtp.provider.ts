import nodemailer, { type Transporter } from 'nodemailer';
import { env } from '../config/env.js';
import type { AlertPayload, AlertProvider } from './provider.js';

/** Email over any SMTP service (Brevo, Gmail app password, Resend SMTP, SES SMTP). */
export class SmtpAlertProvider implements AlertProvider {
  private transporter: Transporter;

  constructor() {
    this.transporter = nodemailer.createTransport({
      host: env.SMTP_HOST,
      port: env.SMTP_PORT,
      secure: env.SMTP_PORT === 465,
      auth: { user: env.SMTP_USER, pass: env.SMTP_PASS },
    });
  }

  async send(a: AlertPayload): Promise<{ id: string }> {
    if (a.channel !== 'email') throw new Error('SmtpAlertProvider only sends email.');
    const info = await this.transporter.sendMail({
      from: env.SMTP_FROM,
      to: a.to,
      subject: a.subject ?? 'SafeCircle Alert',
      text: a.body,
      ...(a.html ? { html: a.html } : {}),
    });
    return { id: info.messageId };
  }
}
