export interface AlertPayload {
  channel: 'email' | 'sms';
  to: string;
  subject?: string;
  /** Plain text. For email this is the text part. */
  body: string;
  /** Email only: the HTML part sent alongside the text. */
  html?: string;
}

export interface AlertProvider {
  send(a: AlertPayload): Promise<{ id: string }>;
}
