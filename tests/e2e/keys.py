import hmac,hashlib,base64,json
S=b"local-test-secret-at-least-32-characters-long"
b=lambda x:base64.urlsafe_b64encode(x).rstrip(b"=")
def jwt(role):
    h=b(json.dumps({"alg":"HS256","typ":"JWT"}).encode())+b"."+b(json.dumps({"role":role,"iss":"supabase","exp":2200000000}).encode())
    return (h+b"."+b(hmac.new(S,h,hashlib.sha256).digest())).decode()
print(f"export ANON_KEY={jwt('anon')}\nexport SERVICE_KEY={jwt('service_role')}")
