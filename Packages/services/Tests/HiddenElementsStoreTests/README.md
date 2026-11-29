# HiddenElementsStoreTests

`HiddenElementsStoreTests` (DEV-1019): lines are kept per profile and never seen by another; they survive a new store on the same directory; a private profile keeps and takes none; lines that aren't a site and a plain selector are refused; a site's list holds its own and its parent domains' lines; observers hear only the profile that changed; the lines from uBlock Origin's My filters come over once, after the profile's own, and a second conversion brings nothing; `retain` forgets the files of profiles that are gone.
