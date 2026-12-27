import Sheet from "./Sheet";
export const dynamic = "force-dynamic";
export default async function Page(props: { params: Promise<{ id: string }>; searchParams: Promise<Record<string, string | undefined>> }) {
  return <Sheet params={props.params} searchParams={props.searchParams} />;
}
