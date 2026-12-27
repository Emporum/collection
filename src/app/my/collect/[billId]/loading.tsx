import { PageSkeleton } from "@/components/shared/Skeletons";

// Shown while this screen's server data loads. The sidebar / tab bar live in the layout, so only the content area is replaced.
export default function MyCollectBillidLoading() {
  return <PageSkeleton title="Loading bill" kpis={6} rows={0} />;
}
