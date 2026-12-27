import { PageSkeleton } from "@/components/shared/Skeletons";

// Shown while this screen's server data loads. The sidebar / tab bar live in the layout, so only the content area is replaced.
export default function HandoversLoading() {
  return <PageSkeleton title="Loading handovers" rows={5} cols={4} />;
}
