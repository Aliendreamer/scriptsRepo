<#assign setsPassword = (requiredActions![])?seq_contains("UPDATE_PASSWORD")>
DnD Companion

<#if setsPassword>An account was created for you. Set your password to sign in.<#else>Finish setting up your DnD Companion account.</#if>

<#if setsPassword>Set your password<#else>Continue</#if>: ${link}

This link expires in ${linkExpirationFormatter(linkExpiration)}. If you did not expect this email, you can ignore it.
