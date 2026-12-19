<#assign setsPassword = (requiredActions![])?seq_contains("UPDATE_PASSWORD")>
DnD Companion

<#if setsPassword>Use the link below to set your DnD Companion password.<#else>Finish setting up your DnD Companion account.</#if>

<#if setsPassword>Set your password<#else>Continue</#if>: ${link}

This link expires in ${linkExpirationFormatter(linkExpiration)}. If you did not expect this email, you can ignore it.
