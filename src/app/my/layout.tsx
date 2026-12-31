import { InstallBanner } from "@/components/pwa/InstallBanner";

// Presentation only: every page under /my still runs requireSalesperson() itself.
export default function MyLayout({ children }: { children: React.ReactNode }) {
  return <><InstallBanner />{children}</>;
}
