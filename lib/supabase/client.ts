import { createBrowserClient } from "@supabase/ssr";
import {
  getPublicSupabaseAnonKey,
  getPublicSupabaseUrl,
} from "@/lib/supabase/env";

export function createSupabaseBrowserClient() {
  return createBrowserClient(
    getPublicSupabaseUrl(),
    getPublicSupabaseAnonKey(),
  );
}
