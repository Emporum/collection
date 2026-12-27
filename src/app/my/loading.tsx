import { PageSkeleton } from "@/components/shared/Skeletons";

// Shown while this screen's server data loads. The sidebar / tab bar live in the layout, so only the content area is replaced.
export default function MyLoading() {
  return <PageSkeleton title="Loading your bills" kpis={6} rows={2} cols={2} />;
}
