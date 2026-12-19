<#assign setsPassword = (requiredActions![])?seq_contains("UPDATE_PASSWORD")>
<html>
<body style="margin:0;padding:24px 12px;background:#0E1018;font-family:'Alegreya Sans',Arial,sans-serif;color:#E7E9F2;">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center">
<table role="presentation" width="480" cellpadding="0" cellspacing="0" style="max-width:480px;width:100%;background:#171A27;border:1px solid #2A2F48;border-radius:14px;">
<tr><td style="padding:28px 24px;">
<h1 style="margin:0 0 16px 0;font-family:'Grenze Gotisch',Georgia,serif;font-size:32px;font-weight:700;color:#E8B65A;">DnD Companion</h1>
<p style="margin:0 0 20px 0;font-size:16px;line-height:1.5;color:#E7E9F2;"><#if setsPassword>An account was created for you. Set your password to sign in.<#else>Finish setting up your DnD Companion account.</#if></p>
<p style="margin:0 0 20px 0;"><a href="${link}" style="display:inline-block;background:#8B7CF6;color:#0E1018;font-weight:700;text-decoration:none;padding:10px 18px;border-radius:10px;"><#if setsPassword>Set your password<#else>Continue</#if></a></p>
<p style="margin:0;font-size:13px;color:#8A90A6;">This link expires in ${linkExpirationFormatter(linkExpiration)}. If you did not expect this email, you can ignore it.</p>
</td></tr></table>
</td></tr></table>
</body>
</html>
