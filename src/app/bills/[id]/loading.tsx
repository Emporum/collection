import { PageSkeleton } from "@/components/shared/Skeletons";

// Shown while this screen's server data loads. The sidebar / tab bar live in the layout, so only the content area is replaced.
export default function BillsIdLoading() {
  return <PageSkeleton title="Loading bill" kpis={4} rows={4} cols={4} />;
}
