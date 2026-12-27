import { cn } from "@/lib/utils";

// A flat placeholder block. It does NOT animate itself: the pulse lives once on the wrapper that holds a group of blocks (see
// shared/Skeletons.tsx), so a page of 60 blocks runs one animation instead of 60.
function Skeleton({ className, ...props }: React.HTMLAttributes<HTMLDivElement>) {
  return <div className={cn("rounded-lg bg-secondary", className)} {...props} />;
}

export { Skeleton };
