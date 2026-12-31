import { REPOSITORY_URL } from "../site/links";

export const BUNDLE_ID = "com.mirageml.mirage";
/** Where people reach a maintainer. Shown in the app and on its web pages. */
export const SUPPORT_URL = `${REPOSITORY_URL}/issues`;
export const appPath = (id: string) => `/apps/${id}`;
/** Opens an installed copy of Mirage from any page, unlike a same-site link. */
export const appDeepLink = (id: string) => `mirage://apps/${id}`;
