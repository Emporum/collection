import "server-only";

export type SendResult = { sent: true } | { sent: false; reason: "NOT_CONFIGURED" | "PROVIDER_ERROR" };

// Resend HTTP API. The link (which contains the raw token) is never logged. Not exercised against a real provider in tests.
export async function sendInvitationEmail(to: string, link: string, salespersonName: string, businessName: string): Promise<SendResult> {
  const key = process.env.RESEND_API_KEY, from = process.env.EMAIL_FROM;
  if (!key || !from) return { sent: false, reason: "NOT_CONFIGURED" };
  const esc = (s: string) => s.replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]!));
  try {
    const r = await fetch("https://api.resend.com/emails", { method: "POST", headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ from, to: [to], subject: `${businessName} invited you to Collection`,
        text: `Hi ${salespersonName},\n\n${businessName} invited you to record collections. Set your password here (valid for 7 days, single use):\n${link}\n\nIf you did not expect this, ignore this email.`,
        html: `<p>Hi ${esc(salespersonName)},</p><p>${esc(businessName)} invited you to record collections.</p><p><a href="${esc(link)}">Set your password</a> (valid for 7 days, single use).</p><p>If you did not expect this, ignore this email.</p>` }) });
    if (!r.ok) console.error("email_error", r.status);   // status only: never the address, link or response body
    return r.ok ? { sent: true } : { sent: false, reason: "PROVIDER_ERROR" };
  } catch { console.error("email_error", "NETWORK"); return { sent: false, reason: "PROVIDER_ERROR" }; }
}
