"use server";

import { headers } from "next/headers";
import { createSupabaseServerClient } from "@/lib/supabase/server";

type AuthInput = {
  mode: "signin" | "signup";
  email: string;
  password: string;
  confirmPassword?: string;
  displayName?: string;
  acceptedTerms: boolean;
};

export type AuthActionResult =
  | { ok: true; redirectTo: string }
  | { ok: true; pendingVerification: true }
  | { ok: false; error: string };

async function getSiteOrigin() {
  const requestHeaders = await headers();
  const host =
    requestHeaders.get("x-forwarded-host") ?? requestHeaders.get("host");
  const protocol = requestHeaders.get("x-forwarded-proto") ?? "http";

  if (!host) {
    return "http://localhost:3000";
  }

  return `${protocol}://${host}`;
}

export async function authenticate(
  input: AuthInput,
): Promise<AuthActionResult> {
  if (!input.acceptedTerms) {
    return { ok: false, error: "Please accept the terms and privacy policy." };
  }

  const email = input.email.trim();
  const password = input.password;

  if (!email || !password) {
    return { ok: false, error: "Email and password are required." };
  }

  const supabase = await createSupabaseServerClient();

  if (input.mode === "signup") {
    if (password !== input.confirmPassword) {
      return { ok: false, error: "Passwords do not match." };
    }

    const { data: signUpData, error } = await supabase.auth.signUp({
      email,
      password,
      options: {
        data: { display_name: input.displayName?.trim() || email.split("@")[0] },
        emailRedirectTo: `${await getSiteOrigin()}/auth/callback`,
      },
    });

    if (error) {
      return { ok: false, error: error.message };
    }

    if (signUpData.user && signUpData.user.identities?.length === 0) {
      return {
        ok: false,
        error:
          "An account with this email already exists. Please sign in instead.",
      };
    }

    if (!signUpData.session) {
      return { ok: true, pendingVerification: true };
    }
  } else {
    const { error } = await supabase.auth.signInWithPassword({
      email,
      password,
    });

    if (error) {
      return { ok: false, error: error.message };
    }
  }

  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    return { ok: false, error: "Unable to load user session." };
  }

  await supabase.from("profiles").upsert(
    {
      user_id: user.id,
      display_name:
        (user.user_metadata?.display_name as string | undefined) ||
        email.split("@")[0],
    },
    { onConflict: "user_id" },
  );

  const { data: profile } = await supabase
    .from("profiles")
    .select("onboarding_completed")
    .eq("user_id", user.id)
    .maybeSingle();

  return {
    ok: true,
    redirectTo: profile?.onboarding_completed ? "/" : "/onboarding",
  };
}
