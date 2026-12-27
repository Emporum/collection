/**
 * Brand constants. Collection is a sister product of EduTrack, both created by Emporum, and shares its design language.
 * The credit link defaults to the official address; a deployment can override it with NEXT_PUBLIC_EMPORUM_URL (https only).
 */
export const PRODUCT_NAME = "Collection";
export const CREATOR_NAME = "Emporum";
export const EMPORUM_DEFAULT_URL = "https://emporum.netlify.app/";

export function getEmporumUrl(): string {
  const raw = process.env.NEXT_PUBLIC_EMPORUM_URL?.trim();   // literal expression so Next can inline it for client bundles
  if (!raw) return EMPORUM_DEFAULT_URL;
  try {
    const url = new URL(raw);
    if (url.protocol !== "https:" || url.username || url.password) return EMPORUM_DEFAULT_URL;
    return url.toString();
  } catch { return EMPORUM_DEFAULT_URL; }
}
