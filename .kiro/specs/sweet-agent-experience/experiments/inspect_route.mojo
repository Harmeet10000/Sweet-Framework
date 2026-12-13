from declarations import UserLookup, dispatch


def main():
    print(
        UserLookup.operation,
        UserLookup.method,
        UserLookup.path,
        UserLookup.port,
        UserLookup.middleware,
    )
    print(
        UserLookup.max_id,
        UserLookup.ok,
        UserLookup.missing,
        UserLookup.invalid,
        UserLookup.denied,
        UserLookup.scratch,
    )
    print(UserLookup.summary)
    for id in [-1, 0, 7, 8, 2147483647, 2147483648]:
        for authorized in range(2):
            for found in range(2):
                print(
                    id,
                    authorized,
                    found,
                    dispatch(id, authorized == 1, found == 1),
                )
