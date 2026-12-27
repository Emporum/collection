import { requireSalesperson } from "@/lib/auth";
import { printResponse } from "@/lib/routeSheetServer";
export const dynamic = "force-dynamic";
export async function GET(_req: Request, props: { params: Promise<{ id: string }> }) {
  await requireSalesperson();
  return printResponse("sp_route_sheet_page", (await props.params).id);
}
