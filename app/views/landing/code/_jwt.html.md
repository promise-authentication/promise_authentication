    {
      "aud": "example.com"
      "iss: "promiseauthentication.org"
      "iat": <%= Time.now.to_i %>,
      "exp": <%= (Time.now + Authentication::IdToken::LIFETIME).to_i %>,
      "sub": "08f57098-dbb6-45fb-8b19-d5213d681c51"
    }
