export interface AlertPayload {
  channel: 'email' | 'sms';
  to: string;
  subject?: string;
  body: string;
}

export interface AlertProvider {
  send(a: AlertPayload): Promise<{ id: string }>;
}
