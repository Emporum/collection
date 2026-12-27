import { PageSkeleton } from "@/components/shared/Skeletons";

// Shown while this screen's server data loads. The sidebar / tab bar live in the layout, so only the content area is replaced.
export default function ArchiveLoading() {
  return <PageSkeleton title="Loading archive" filters rows={10} cols={6} />;
}
