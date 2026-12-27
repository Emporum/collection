/** @type {import('next').NextConfig} */
export default {
  reactStrictMode: true,
  async headers() {
    // Invitation links carry a secret token in the path: never leak it through the Referer header, and never cache it.
    return [{ source: "/invite/:token*", headers: [{ key: "Referrer-Policy", value: "no-referrer" }, { key: "Cache-Control", value: "no-store" }] },
            { source: "/:path*", headers: [{ key: "X-Content-Type-Options", value: "nosniff" }, { key: "X-Frame-Options", value: "DENY" }] }];
  },
};
