// Maps the machine-readable codes the database raises (RAISE EXCEPTION 'CODE') to messages a person can act on.
// tests/errors.test.ts parses every migration and fails if a raised code is neither mapped here nor listed in INTERNAL_CODES,
// so a new database error can never silently fall through to the generic message.

export const ERROR_MESSAGES: Record<string, string> = {
  OVERPAYMENT: "That amount is more than what is still available on the bill.",
  NO_BALANCE: "This bill has no balance left to collect.",
  DUPLICATE_BILL: "That bill number already exists.",
  DUPLICATE_BILL_IN_REQUEST: "The same bill was selected twice.",
  ALREADY_ASSIGNED: "One of the bills is already assigned. Release or reassign it first.",
  BILL_NOT_ASSIGNABLE: "Only bills with a balance can be assigned.",
  ALREADY_REVERSED: "This payment has already been reversed.",
  REASON_REQUIRED: "Enter a reason (at least 3 characters).",
  NOTE_REQUIRED: "Enter a note (at least 3 characters).",
  SALESPERSON_NOT_FOUND: "Choose an active salesperson.",
  SALESPERSON_INACTIVE: "That salesperson is deactivated.",
  NOT_ASSIGNED: "This bill is not currently assigned to you.",
  RETURN_PENDING: "A return request is pending for this bill, so collection is paused.",
  INVALID_AMOUNT: "Check the amount: it must be positive with at most 2 decimals.",
  INVALID_METHOD: "Choose a payment method.",
  FUTURE_DATE: "The payment date cannot be in the future.",
  DATE_BEFORE_BILL: "The payment date cannot be before the bill date.",
  IDEMPOTENCY_CONFLICT: "This form was already submitted with different details. Reload and try again.",
  IDEMPOTENCY_KEY_REQUIRED: "This form is out of date. Reload the page and try again.",
  ALREADY_VERIFIED: "This collection was already verified.",
  NOT_PENDING: "This item has already been decided.",
  CORRECTION_PENDING: "Decide the pending correction request first.",
  CORRECTION_ALREADY_PENDING: "A correction request is already pending.",
  NOTHING_TO_CORRECT: "Change at least one field.",
  DISCREPANCY_REASON_REQUIRED: "The amounts differ from what was expected. Enter a discrepancy reason.",
  INVALID_TRANSITION: "That step is not allowed in the handover's current state.",
  EMAIL_IN_USE: "That email already belongs to an account or a pending invitation.",
  INVALID_EMAIL: "Enter a valid email address.",
  ALREADY_HAS_ACCOUNT: "This salesperson already has an account.",
  ALREADY_INACTIVE: "Already deactivated.",
  ALREADY_ACTIVE: "That salesperson is already active.",
  SAME_SALESPERSON: "The bill is already with that salesperson.",
  NAME_REQUIRED: "Enter a name.",
  NOT_AUTHORIZED: "Your account is not allowed to do that.",
  // not-found style codes: the record was removed or belongs to someone else
  BILL_NOT_FOUND: "That bill was not found.",
  ASSIGNMENT_NOT_FOUND: "That assignment was not found.",
  HANDOVER_NOT_FOUND: "That handover was not found.",
  ASSIGNMENT_MISMATCH: "That collection no longer matches the bill's assignment. Reload the page and try again.",
  ITEM_NOT_FOUND: "That assigned bill was not found.",
  PAYMENT_NOT_FOUND: "That payment was not found.",
  REQUEST_NOT_FOUND: "That request was not found.",
  SUBMISSION_NOT_FOUND: "That collection was not found.",
  INVITATION_NOT_FOUND: "That invitation no longer exists.",
  INVITATION_NOT_PENDING: "That invitation is no longer pending.",
  DUPLICATE_INVITATION: "An invitation for this salesperson was just created. Reload and try again.",
  // input validation raised by the database
  NO_BILLS: "Select at least one bill.",
  NO_ITEMS: "Enter at least one amount (at most 200 bills per entry).",
  INVALID_BILL: "Choose a valid bill.",
  INVALID_MODE: "Choose a handover type.",
  INVALID_PERIOD: "Choose a period: both dates are required and \u201cfrom\u201d cannot be after \u201cto\u201d.",
  INVALID_STATUS: "That handover status is not valid.",
  INVALID_DUE_DATE: "The due date cannot be before the bill date.",
  INVALID_ROUTE: "Choose an active route from your business.",
  INVALID_ROUTE_NAME: "Enter a route name (up to 80 characters).",
  INVALID_WEEKDAY: "Choose a weekday from Monday to Sunday.",
  DUPLICATE_ROUTE_NAME: "A route with that name already exists.",
  ROUTE_NOT_FOUND: "That route was not found.",
  ROUTE_HAS_BILLS: "This route still has bills. Deactivate it instead of deleting it.",
  BILL_NOT_FOUND_OR_NOT_OWNED: "One or more bills could not be found. Nothing was changed.",
  ROUTE_ASSIGNMENT_LIMIT_500: "A maximum of 500 bills can be assigned to a route at once.",
  DUPLICATE_BILL_IDS: "The same bill was selected more than once.",
  INVALID_NUMBER: "That bill number is not valid (prefix up to 20 characters, number at the end, padding up to 12).",
  SERIES_EXHAUSTED: "Could not find the next free number for that prefix. Enter one manually.",
  INVALID_CURSOR: "That page link is not valid. Go back to the first page.",
  HANDOVER_KEY_CONFLICT: "An earlier attempt from this form was already saved with different details. Check the handover records below.",
  TEXT_TOO_LONG: "A text field is too long (names and references up to 100 characters, notes up to 500).",
};

// Raised by the database but handled by code, never shown as-is: the invitation-acceptance flow (lib/acceptInvitation.ts decides
// what to tell the invitee), client-generated tokens, and the immutability guards.
export const INTERNAL_CODES: ReadonlySet<string> = new Set([
  "ACCOUNT_ALREADY_LINKED", "ACCOUNT_NOT_CREATED_BY_INVITATION", "CLAIM_LOST", "EMAIL_MISMATCH", "INVALID_TOKEN",
  "INVITATION_ALREADY_ACCEPTED", "INVITATION_INVALID", "INVITATION_REVOKED", "IMMUTABLE_RECORD", "PROFILE_IDENTITY_IMMUTABLE",
  "TOO_MANY_HANDOVERS",   // handover_checks() limit; the Handovers page never sends more than one page of ids
]);

export const GENERIC_ERROR = "Something went wrong. Check the page before trying again.";
export const SESSION_ERROR = "Your session has expired. Log in again.";

const TOKEN = /[A-Z][A-Z0-9_]{2,}/g;
// Exact-token lookup (never substring): "DUPLICATE_BILL_IN_REQUEST" must not be reported as "DUPLICATE_BILL".
export function errorCode(message: string): string | null {
  for (const t of message.match(TOKEN) ?? []) if (t in ERROR_MESSAGES || INTERNAL_CODES.has(t)) return t;
  return null;
}
export function friendlyError(message: string, sqlState?: string | null): string {
  if (/_len_chk/.test(message)) return ERROR_MESSAGES.TEXT_TOO_LONG!;
  const code = errorCode(message);
  if (code && code in ERROR_MESSAGES) return ERROR_MESSAGES[code]!;
  if (/jwt (expired|invalid)|invalid jwt/i.test(message) || sqlState === "PGRST301") return SESSION_ERROR;
  if (sqlState === "42501" || /permission denied|row-level security/i.test(message)) return ERROR_MESSAGES.NOT_AUTHORIZED!;
  return GENERIC_ERROR;
}
// The code (never the message, which can contain row data) is what gets logged.
export function loggableCode(message: string, sqlState?: string | null): string { return errorCode(message) ?? sqlState ?? "UNKNOWN"; }
