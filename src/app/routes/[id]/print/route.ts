import { requireOwner } from "@/lib/auth";
import { printResponse } from "@/lib/routeSheetServer";
export const dynamic = "force-dynamic";
export async function GET(_req: Request, props: { params: Promise<{ id: string }> }) {
  await requireOwner();
  return printResponse("owner_route_sheet_page", (await props.params).id);
}
