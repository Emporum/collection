import { PageSkeleton } from "@/components/shared/Skeletons";

// Shown while this screen's server data loads. The sidebar / tab bar live in the layout, so only the content area is replaced.
export default function DashboardLoading() {
  return <PageSkeleton title="Loading dashboard" kpis={11} rows={3} cols={2} />;
}
