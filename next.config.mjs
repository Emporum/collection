/** @type {import('next').NextConfig} */
const security = [
  { key: "X-Content-Type-Options", value: "nosniff" },
  { key: "X-Frame-Options", value: "DENY" },
  { key: "Content-Security-Policy", value: "frame-ancestors 'none'; base-uri 'self'; object-src 'none'; form-action 'self'" },
  { key: "Referrer-Policy", value: "strict-origin-when-cross-origin" },
  { key: "Permissions-Policy", value: "camera=(), microphone=(), geolocation=()" },
  { key: "Strict-Transport-Security", value: "max-age=31536000" },
];
export default {
  reactStrictMode: true,
  poweredByHeader: false,
  images: { unoptimized: true },   // the app has no next/image: keep the image optimizer out of the attack surface
  async headers() {
    // Order matters: the later, specific rule wins. Invitation links carry a secret token: never leak or cache it.
    return [{ source: "/:path*", headers: security },
            { source: "/invite/:token*", headers: [{ key: "Referrer-Policy", value: "no-referrer" }, { key: "Cache-Control", value: "no-store" }] }];
  },
};
