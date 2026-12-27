import { PageSkeleton } from "@/components/shared/Skeletons";

// Shown while this screen's server data loads. The sidebar / tab bar live in the layout, so only the content area is replaced.
export default function MyHandoversLoading() {
  return <PageSkeleton title="Loading handovers" rows={4} cols={3} />;
}
